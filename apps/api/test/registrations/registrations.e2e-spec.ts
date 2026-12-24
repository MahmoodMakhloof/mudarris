import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { CLOCK } from '../../src/common/clock';
import { signFormToken } from '../../src/registrations/form-token';
import { TURNSTILE_VERIFIER } from '../../src/registrations/turnstile';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const NOW = 1_800_000_000_000;

describe('public registrations', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let now = NOW;
  let turnstileResult = true;
  const clock = () => now;
  const secret = loadEnv().FORM_TOKEN_SECRET;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb, {
      trustProxy: 1,
      overrides: [
        { token: CLOCK, value: clock },
        { token: TURNSTILE_VERIFIER, value: { verify: async () => turnstileResult } },
      ],
    }));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    now = NOW;
    turnstileResult = true;
  });

  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const http = () => request(app.getHttpServer());
  let n = 0;

  async function teacher(slug: string) {
    const t = await signupTeacher(app, `t${++n}@mail.com`, { 'X-Forwarded-For': `10.200.0.${n}` });
    await tdb.owner.query('update tenants set slug = $1 where id = $2', [slug, t.tenantId]);
    return t;
  }
  let phoneN = 0;
  const body = (t: { tenantId: string }, extra: Record<string, unknown> = {}) => ({
    name: `Student Number ${++phoneN}`,
    gradeYear: '1st_secondary',
    parentPhone: '01012345678',
    areaName: 'Nasr City',
    formToken: signFormToken(secret, t.tenantId, now - 5_000),
    ...extra,
  });
  let ipN = 0;
  const freshIp = () => `10.50.${Math.floor(++ipN / 250)}.${ipN % 250}`;
  const submit = (slug: string, b: object, ip = freshIp()) =>
    http().post(`/public/t/${slug}/registrations`).set('X-Forwarded-For', ip).send(b);
  const rows = async (t: { tenantId: string }) =>
    (await tdb.owner.query('select * from pending_registrations where tenant_id = $1', [t.tenantId])).rows;

  it('serves the form config and rejects unknown slugs', async () => {
    const a = await teacher('mr-ahmed');
    const r = await http().get('/public/t/mr-ahmed/registration-form');
    expect(r.status).toBe(200);
    expect(r.body.gradeYears).toHaveLength(12);
    expect(r.body.exemptionReasons).toEqual([{ key: 'father_deceased', label: 'الأب متوفى' }]);
    expect(r.body.turnstileSiteKeyRequired).toBe(false);
    expect(typeof r.body.formToken).toBe('string');
    expect(a.tenantId).toBeTruthy();
    const nf = await http().get('/public/t/nobody/registration-form');
    expect(nf.status).toBe(404);
    expect(nf.body.error.code).toBe('not_found');
    expect((await submit('nobody', { name: 'x' })).status).toBe(404);
  });

  it('GET limits gradeYears to the grades taught', async () => {
    const a = await teacher('mr-ahmed');
    await postCommands(app, a.accessToken, [cmd('profile.patch', { fields: { gradesTaught: ['1st_secondary', '2nd_secondary'] } })]);
    const r = await http().get('/public/t/mr-ahmed/registration-form');
    expect(r.body.gradeYears).toEqual(['1st_secondary', '2nd_secondary']);
    const bad = await submit('mr-ahmed', body(a, { gradeYear: '1st_primary' }));
    expect(bad.status).toBe(400);
  });

  it('accepts a registration and shows it in the teacher feed', async () => {
    const a = await teacher('mr-ahmed');
    const r = await submit('mr-ahmed', body(a, { parentPhone: '٠١٠١٢٣٤٥٦٧٨' }));
    expect(r.status).toBe(202);
    expect(r.body).toEqual({ status: 'received' });
    expect(await rows(a)).toHaveLength(1);
    const feed = await http().get('/sync/changes?after=0').set(bearer(a.accessToken));
    const e = feed.body.changes.find((c: { entity: string }) => c.entity === 'pending_registrations');
    expect(e.op).toBe('upsert');
    expect(e.data).toMatchObject({ parentPhone: '01012345678', gradeYear: '1st_secondary', areaName: 'Nasr City', phone: null });
    expect(typeof e.data.submittedAt).toBe('string');
  });

  describe('the group asked for', () => {
    const groups = async (a: { accessToken: string }) => {
      const [first, third] = [randomUUID(), randomUUID()];
      const r = await postCommands(app, a.accessToken, [
        cmd('group.create', { id: first, name: 'Sat', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', schedule: [{ day: 'saturday', time: '16:00', durationMinutes: 90 }] }),
        cmd('group.create', { id: third, name: 'Sun', subject: 'Math', stage: 'secondary', gradeYear: '3rd_secondary' }),
      ]);
      expect(r.body.results.map((x) => x.status)).toEqual(['applied', 'applied']);
      return { first, third };
    };

    it('the form offers what the page shows; the wish reaches the teacher, in the row and in the alert', async () => {
      const a = await teacher('mr-ahmed');
      const { first } = await groups(a);
      const form = (await http().get('/public/t/mr-ahmed/registration-form')).body;
      expect(form.groups).toEqual([
        { id: first, name: 'Sat', subject: 'Math', gradeYear: '1st_secondary', isOnline: false, full: false, slots: [{ day: 'saturday', time: '16:00', durationMinutes: 90 }] },
        expect.objectContaining({ name: 'Sun', gradeYear: '3rd_secondary' }),
      ]);
      expect((await submit('mr-ahmed', body(a, { groupId: first }))).status).toBe(202);
      expect(await rows(a)).toMatchObject([{ group_id: first }]);
      const feed = await http().get('/sync/changes?after=0').set(bearer(a.accessToken));
      expect(feed.body.changes.find((c: { entity: string }) => c.entity === 'pending_registrations').data.groupId).toBe(first);
      const alert = await tdb.owner.query(`select body from notifications where tenant_id = $1 and kind = 'pending_registration'`, [a.tenantId]);
      expect(alert.rows[0].body).toContain('عايز مجموعة Sat');
    });

    it('a group of another grade, of another teacher, hidden or gone is left out, and the request is still taken', async () => {
      const a = await teacher('mr-ahmed');
      const { first, third } = await groups(a);
      const b = await teacher('ms-mona');
      const other = await groups(b);
      for (const groupId of [third, other.first, randomUUID(), null]) {
        expect((await submit('mr-ahmed', body(a, { groupId }))).status).toBe(202);
      }
      expect((await rows(a)).map((r) => r.group_id)).toEqual([null, null, null, null]);
      expect((await submit('mr-ahmed', body(a, { groupId: 'x' }))).status).toBe(400);

      await postCommands(app, a.accessToken, [cmd('profile.patch', { fields: { pageShowSchedule: false } })]);
      expect((await http().get('/public/t/mr-ahmed/registration-form')).body.groups).toEqual([]);
      expect((await submit('mr-ahmed', body(a, { groupId: first, parentPhone: '01112345678' }))).status).toBe(202);
      expect((await rows(a)).every((r) => r.group_id === null)).toBe(true);
    });

    it('sent again with another group: the last wish stands, in the same request', async () => {
      const a = await teacher('mr-ahmed');
      const { first, third } = await groups(a);
      const again = (extra: object) => submit('mr-ahmed', body(a, { name: 'Mona Ali Hassan', ...extra }));
      await again({ groupId: first });
      await again({ groupId: third, gradeYear: '3rd_secondary' });
      expect(await rows(a)).toMatchObject([{ group_id: third, grade_year: '3rd_secondary' }]);
      await again({});
      expect(await rows(a)).toMatchObject([{ group_id: third, grade_year: '3rd_secondary' }]);
    });
  });

  it('GET -> POST round trip: the served form token works after 4 s and not before, and expires after 2 h', async () => {
    const a = await teacher('mr-ahmed');
    const form = async () => (await http().get('/public/t/mr-ahmed/registration-form')).body.formToken as string;
    const { formToken: _signed, ...rest } = body(a);
    void _signed;

    // Served at NOW, submitted 1 s later: too fast -> silent 202, nothing stored.
    const early = await form();
    now = NOW + 1_000;
    expect((await submit('mr-ahmed', { ...rest, formToken: early })).status).toBe(202);
    expect(await rows(a)).toHaveLength(0);

    // Served at NOW, submitted 5 s later: stored.
    now = NOW;
    const ok = await form();
    now = NOW + 5_000;
    expect((await submit('mr-ahmed', { ...rest, formToken: ok })).status).toBe(202);
    expect(await rows(a)).toHaveLength(1);

    // Served at NOW, submitted after 2 h: expired -> 400.
    now = NOW;
    const stale = await form();
    now = NOW + 2 * 3600_000 + 1_000;
    const late = await submit('mr-ahmed', { ...body(a), formToken: stale });
    expect([late.status, late.body.error?.code]).toEqual([400, 'validation_failed']);

    // A token served for another teacher never works here.
    now = NOW;
    await teacher('ms-mona');
    const foreign = (await http().get('/public/t/ms-mona/registration-form')).body.formToken as string;
    now = NOW + 5_000;
    expect((await submit('mr-ahmed', { ...body(a), formToken: foreign })).status).toBe(400);
  });

  it('dedupes the same child (spaces/case) and keeps one row', async () => {
    const a = await teacher('mr-ahmed');
    expect((await submit('mr-ahmed', body(a, { name: 'Mona Ali Hassan' }))).status).toBe(202);
    expect((await submit('mr-ahmed', body(a, { name: '  mona   ALI  hassan ' }))).status).toBe(202);
    expect(await rows(a)).toHaveLength(1);
  });

  it('direction overrides are dropped from the name and the area before they are stored', async () => {
    const a = await teacher('mr-ahmed');
    const r = await submit('mr-ahmed', body(a, { name: 'Yousef Ahmed \u202EAli\u202C', areaName: '\u2067Nasr\u2069 City' }));
    expect(r.status).toBe(202);
    expect(await rows(a)).toMatchObject([{ name: 'Yousef Ahmed Ali', area_name: 'Nasr City' }]);
    // nothing but overrides and spaces is an empty name
    expect((await submit('mr-ahmed', body(a, { name: '\u202E \u202C \u2066\u2069' }))).status).toBe(400);
  });

  it('answers bots with 202 and stores nothing', async () => {
    const a = await teacher('mr-ahmed');
    expect((await submit('mr-ahmed', body(a, { website: 'x' }))).status).toBe(202);
    now += 0;
    const fast = body(a, { formToken: signFormToken(secret, a.tenantId, now - 1_000) });
    expect((await submit('mr-ahmed', fast)).status).toBe(202);
    expect(await rows(a)).toHaveLength(0);
  });

  it('rejects invalid, expired and cross-tenant tokens and malformed fields with 400', async () => {
    const a = await teacher('mr-ahmed');
    const b = await teacher('mr-badawy');
    const expired = signFormToken(secret, a.tenantId, now - 2 * 3600_000 - 1_000);
    for (const extra of [
      { formToken: 'garbage' },
      { formToken: expired },
      { formToken: signFormToken(secret, b.tenantId, now - 5_000) },
      { name: 'abc' },
      { parentPhone: '123' },
      { phone: '999' },
      { areaName: 'x' },
      { gradeYear: 'nope' },
      { exemptionReason: 'not_a_reason' },
    ]) {
      const r = await submit('mr-ahmed', body(a, extra), `10.1.0.${++n}`);
      expect(r.status).toBe(400);
      expect(r.body.error.code).toBe('validation_failed');
    }
    expect(await rows(a)).toHaveLength(0);
  });

  it('rate limits 5 per 10 minutes per IP across tenants', async () => {
    const a = await teacher('mr-ahmed');
    const b = await teacher('mr-badawy');
    for (let i = 0; i < 5; i++) {
      const t = i % 2 ? b : a;
      expect((await submit(i % 2 ? 'mr-badawy' : 'mr-ahmed', body(t, { parentPhone: `0101234567${i}` }), '10.9.9.9')).status).toBe(202);
    }
    const r = await submit('mr-ahmed', body(a), '10.9.9.9');
    expect(r.status).toBe(429);
    expect(r.body.error.code).toBe('rate_limited');
    expect((await submit('mr-ahmed', body(a), '10.9.9.8')).status).toBe(202);
  });

  it('rate limits 60 per hour per tenant', async () => {
    const a = await teacher('mr-ahmed');
    for (let i = 0; i < 60; i++) {
      const r = await submit('mr-ahmed', body(a, { parentPhone: `011${String(i).padStart(8, '0')}` }), `10.2.${Math.floor(i / 200)}.${i}`);
      expect(r.status).toBe(202);
    }
    const r = await submit('mr-ahmed', body(a), '10.3.0.1');
    expect(r.status).toBe(429);
  });

  it('bot and invalid submissions never consume the tenant budget', async () => {
    const a = await teacher('mr-ahmed');
    for (let i = 0; i < 65; i++) {
      const extra = i % 2 ? { website: 'x' } : { name: 'abc' };
      const r = await submit('mr-ahmed', body(a, extra));
      expect([202, 400]).toContain(r.status);
    }
    expect((await submit('mr-ahmed', body(a))).status).toBe(202);
    expect(await rows(a)).toHaveLength(1);
  });

  it('rejects a 3-emoji name (code points) with 400, not 500', async () => {
    const a = await teacher('mr-ahmed');
    const r = await submit('mr-ahmed', body(a, { name: '😀😀😀', areaName: '😀' }));
    expect(r.status).toBe(400);
    expect(r.body.error.code).toBe('validation_failed');
  });

  it('limits waiting children per parent phone to 5', async () => {
    const a = await teacher('mr-ahmed');
    for (let i = 0; i < 5; i++) expect((await submit('mr-ahmed', body(a, { name: `Child Number ${i}` }), `10.4.0.${i}`)).status).toBe(202);
    const r = await submit('mr-ahmed', body(a), '10.4.0.9');
    expect(r.status).toBe(422);
    expect(r.body.error.code).toBe('too_many_pending');
    // an exact duplicate of an existing child is still a quiet 202
    const dup = await submit('mr-ahmed', body(a, { name: 'child  number 1' }), '10.4.0.10');
    expect(dup.status).toBe(202);
    expect(await rows(a)).toHaveLength(5);
  });

  it('404s on both routes when registration is closed', async () => {
    const a = await teacher('mr-ahmed');
    const r = await postCommands(app, a.accessToken, [cmd('profile.patch', { fields: { registrationOpen: false } })]);
    expect(r.body.results[0].status).toBe('applied');
    expect((await http().get('/public/t/mr-ahmed/registration-form')).status).toBe(404);
    expect((await submit('mr-ahmed', body(a))).status).toBe(404);
    expect(await rows(a)).toHaveLength(0);
  });

  it('404s on both routes when the tenant is suspended (registration open); restoring reopens it', async () => {
    const a = await teacher('mr-ahmed');
    await tdb.owner.query("update tenants set status = 'suspended' where id = $1", [a.tenantId]);
    const form = await http().get('/public/t/mr-ahmed/registration-form');
    expect(form.status).toBe(404);
    expect(form.body.error.code).toBe('not_found');
    expect((await submit('mr-ahmed', body(a))).status).toBe(404);
    expect(await rows(a)).toHaveLength(0);
    await tdb.owner.query("update tenants set status = 'active' where id = $1", [a.tenantId]);
    expect((await http().get('/public/t/mr-ahmed/registration-form')).status).toBe(200);
  });

  it('enforces Turnstile only when enabled', async () => {
    const a = await teacher('mr-ahmed');
    const { app: tApp } = await createTestApp(tdb, {
      trustProxy: 1,
      env: { TURNSTILE_ENABLED: true, TURNSTILE_SECRET: 's' },
      overrides: [
        { token: CLOCK, value: clock },
        { token: TURNSTILE_VERIFIER, value: { verify: async () => turnstileResult } },
      ],
    });
    try {
      const go = (extra: Record<string, unknown>) =>
        request(tApp.getHttpServer()).post('/public/t/mr-ahmed/registrations').set('X-Forwarded-For', `10.5.0.${++n}`).send(body(a, extra));
      expect((await request(tApp.getHttpServer()).get('/public/t/mr-ahmed/registration-form')).body.turnstileSiteKeyRequired).toBe(true);
      turnstileResult = false;
      const bad = await go({ turnstileToken: 'tok' });
      expect(bad.status).toBe(403);
      expect(bad.body.error.code).toBe('captcha_failed');
      expect((await go({})).status).toBe(403);
      turnstileResult = true;
      expect((await go({ turnstileToken: 'tok' })).status).toBe(202);
      expect(await rows(a)).toHaveLength(1);
    } finally {
      await tApp.close();
    }
  });

  it("never touches another tenant's data", async () => {
    const a = await teacher('mr-ahmed');
    const b = await teacher('mr-badawy');
    expect((await submit('mr-ahmed', body(a))).status).toBe(202);
    expect(await rows(b)).toHaveLength(0);
    const feed = await http().get('/sync/changes?after=0').set(bearer(b.accessToken));
    expect(feed.body.changes.find((c: { entity: string }) => c.entity === 'pending_registrations')).toBeUndefined();
  });

  it('convert creates the student and tombstones the registration; dismiss deletes; cashier cannot dismiss', async () => {
    const a = await teacher('mr-ahmed');
    await submit('mr-ahmed', body(a, { name: 'Mona Ali Hassan' }), '10.6.0.1');
    await submit('mr-ahmed', body(a, { name: 'Omar Ali Hassan' }), '10.6.0.2');
    const all = await rows(a);
    const mona = all.find((r) => r.name === 'Mona Ali Hassan');
    const omar = all.find((r) => r.name === 'Omar Ali Hassan');
    const conv = await postCommands(app, a.accessToken, [
      cmd('pending_registration.convert', { id: omar.id.toUpperCase(), student: { name: omar.name, parentPhone: omar.parent_phone } }),
    ]);
    expect(conv.body.results[0].status).toBe('applied');
    const studentId = conv.body.results[0].entityId as string;
    const st = await tdb.owner.query('select parent_phone, name from students where id = $1', [studentId]);
    expect(st.rows).toEqual([{ parent_phone: '01012345678', name: 'Omar Ali Hassan' }]);
    expect((await rows(a)).map((r) => r.id)).toEqual([mona.id]);
    const feed = await http().get('/sync/changes?after=0').set(bearer(a.accessToken));
    expect(feed.body.changes.find((c: { id: string }) => c.id === omar.id)).toMatchObject({ entity: 'pending_registrations', op: 'delete', data: null });
    expect((await tdb.owner.query("select 1 from audit_log where action = 'pending_registration.converted' and entity_id = $1", [omar.id])).rowCount).toBe(1);

    // a convert that fails validation leaves the registration in place
    const bad = await postCommands(app, a.accessToken, [cmd('pending_registration.convert', { id: mona.id, student: { name: 'x', groupId: randomUUID() } })]);
    expect(bad.body.results[0].status).toBe('rejected');
    expect((await rows(a)).map((r) => r.id)).toEqual([mona.id]);
    const missing = await postCommands(app, a.accessToken, [cmd('pending_registration.convert', { id: randomUUID(), student: { name: 'x' } })]);
    expect(missing.body.results[0]).toMatchObject({ status: 'rejected', code: 'not_found' });

    // cashier cannot dismiss
    const created = await http().post('/staff').set(bearer(a.accessToken)).send({ email: 'c@mail.com', displayName: 'C', role: 'cashier' });
    expect(created.status).toBe(201);
    const l = await http().post('/auth/login').send({ email: 'c@mail.com', password: created.body.initialPassword });
    const c = await http()
      .post('/auth/change-password')
      .set(bearer(l.body.accessToken))
      .send({ currentPassword: created.body.initialPassword, newPassword: 'newsecret123', refreshToken: l.body.refreshToken });
    expect(c.status).toBe(204);
    const login = await http().post('/auth/refresh').send({ refreshToken: l.body.refreshToken });
    const denied = await postCommands(app, login.body.accessToken, [cmd('pending_registration.dismiss', { id: mona.id })]);
    expect(denied.body.results[0]).toMatchObject({ status: 'rejected', code: 'forbidden' });
    expect(await rows(a)).toHaveLength(1);

    const ok = await postCommands(app, a.accessToken, [cmd('pending_registration.dismiss', { id: mona.id })]);
    expect(ok.body.results[0].status).toBe('applied');
    expect(await rows(a)).toHaveLength(0);
    const audit = await tdb.owner.query("select data from audit_log where action = 'pending_registration.dismissed' and entity_id = $1", [mona.id]);
    expect(audit.rows).toHaveLength(1);
    expect(audit.rows[0].data.before).toMatchObject({ id: mona.id, name: mona.name, parentPhone: mona.parent_phone });
    expect((await postCommands(app, a.accessToken, [cmd('pending_registration.dismiss', { id: mona.id })])).body.results[0]).toMatchObject({ code: 'not_found' });
  });
});
