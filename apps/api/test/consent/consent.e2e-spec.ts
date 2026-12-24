import { randomBytes, randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { sign } from 'jsonwebtoken';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { CLOCK } from '../../src/common/clock';
import { signFormToken } from '../../src/registrations/form-token';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { familyToken } from '../support/family';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

const NOW = Date.parse('2026-12-24T10:00:00Z');
const NAME = 'محمد أحمد علي';
const TEXT_2 = `${'أوافق على حفظ بيانات الطالب. '.repeat(6).trim()}\n\nنص جديد.`;

/** The guardian's consent (migration 0043): off until the admin says so, then asked everywhere a parent passes. */
describe("the guardian's consent", () => {
  let tdb: TestDb;
  let app: INestApplication;
  let now = NOW;
  const env = loadEnv();

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb, { trustProxy: 1, overrides: [{ token: CLOCK, value: () => now }] }));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    now = NOW;
    await tdb.truncate();
    await tdb.owner.query('update consent_settings set asked = false, version = 1, accepted_from = 1');
    await tdb.owner.query('delete from consent_texts where version > 1');
  });

  const http = () => request(app.getHttpServer());
  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  let ip = 0;
  const from = () => ({ 'X-Forwarded-For': `10.90.${Math.floor(++ip / 250)}.${ip % 250}` });

  async function adminToken(): Promise<string> {
    const [id, sid] = [randomUUID(), randomUUID()];
    await tdb.owner.query("insert into platform_admins(id, email, password_hash, totp_secret_enc) values ($1, $2, 'x', '\\x00')", [id, `${id}@admin.test`]);
    await tdb.owner.query(
      "insert into platform_admin_sessions(id, admin_id, token_hash, absolute_expires_at) values ($1, $2, $3, now() + interval '12 hours')",
      [sid, id, randomBytes(32)],
    );
    return sign({ sub: id, sid, typ: 'admin' }, env.ADMIN_JWT_SECRET, { algorithm: 'HS256', expiresIn: 600 });
  }
  const switchOn = async () => {
    const admin = await adminToken();
    await http().put('/admin/consent').set(bearer(admin)).send({ asked: true, reason: 'المحامي وافق' }).expect(200);
    return admin;
  };

  let n = 0;
  async function teacher(slug = `mr-${++n}`) {
    const t = await signupTeacher(app, `c${++n}@mail.com`, from());
    await tdb.owner.query('update tenants set slug = $1 where id = $2', [slug, t.tenantId]);
    return { ...t, slug };
  }
  async function student(t: { accessToken: string }, name = 'أحمد محمد') {
    const r = await http().post('/students').set(bearer(t.accessToken)).send({ name });
    expect(r.status).toBe(201);
    const id = r.body.id as string;
    const codes = (await http().get(`/students/${id}/access-codes`).set(bearer(t.accessToken))).body as { parent: string; student: string };
    return { id, codes };
  }
  const welcome = (code: string) => http().post('/public/family/welcome').set(from()).send({ code });
  const byLink = (code: string, body: object = { version: 1, guardianName: NAME }) => http().post('/public/family/consent').set(from()).send({ code, ...body });
  const records = async (studentId: string) =>
    (await tdb.owner.query('select * from guardian_consents where student_id = $1 order by decided_at, id', [studentId])).rows;

  it('nobody is asked anything until the admin says so', async () => {
    const t = await teacher();
    const s = await student(t);
    expect((await http().get(`/public/t/${t.slug}/registration-form`)).body.consent).toBeNull();
    const w = await welcome(s.codes.parent).expect(200);
    expect(w.headers['cache-control']).toBe('no-store');
    expect(w.body).toMatchObject({ scope: 'parent', student: { name: 'أحمد محمد' }, teacher: { displayName: expect.any(String), honorific: expect.any(String) }, consent: null });
    // Whose code it is, and nothing more about either of them.
    expect(Object.keys(w.body.teacher).sort()).toEqual(['branding', 'displayName', 'gender', 'honorific']);
    expect((await byLink(s.codes.parent)).body.error.code).toBe('consent_changed');
    const device = await familyToken(app, t.accessToken, s.id, 'parent');
    expect((await http().get('/family/consent').set('Authorization', `Family ${device}`)).body).toEqual({ consent: null });
    expect((await http().get(`/students/${s.id}/consent`).set(bearer(t.accessToken))).body).toEqual({ asked: false, status: 'none', at: null, source: null, guardianName: null });
    expect((await http().get('/public/consent')).status).toBe(404);
    expect(await records(s.id)).toEqual([]);
  });

  it('a parent reads it behind the link and agrees once; the record says who, when and to what', async () => {
    await switchOn();
    const t = await teacher();
    const s = await student(t);
    const before = (await welcome(s.codes.parent)).body.consent;
    expect(before).toMatchObject({ version: 1, status: 'none' });
    expect(before.text).toContain('بصفتي ولي أمر الطالب');

    for (const bad of [{ version: 1, guardianName: ' ' }, { version: 1 }, { guardianName: NAME }, { version: 1, guardianName: 'x'.repeat(81) }]) {
      expect((await byLink(s.codes.parent, bad)).status).toBe(400);
    }
    // He agrees to what he read, not to another text.
    expect((await byLink(s.codes.parent, { version: 2, guardianName: NAME })).body.error.code).toBe('consent_changed');

    const yes = await byLink(s.codes.parent, { version: 1, guardianName: `  محمد   أحمد علي ` }).expect(200);
    expect(yes.body).toEqual({ status: 'given', at: '2026-12-24T10:00:00.000Z', source: 'link', guardianName: NAME });
    now += 60_000;
    expect((await byLink(s.codes.parent)).body.at).toBe('2026-12-24T10:00:00.000Z');
    expect(await records(s.id)).toHaveLength(1);
    expect((await welcome(s.codes.parent)).body.consent).toMatchObject({ status: 'given', source: 'link' });

    // The student's own code opens the page, but he cannot speak for his guardian.
    expect((await welcome(s.codes.student)).body).toMatchObject({ scope: 'student', consent: null });
    expect((await byLink(s.codes.student)).status).toBe(403);
    expect((await welcome('AAAA-BBBB-CCCC')).body.error.code).toBe('invalid_code');
    expect((await byLink('AAAA-BBBB-CCCC')).status).toBe(404);

    const log = await tdb.owner.query("select actor_type, entity_id, data from audit_log where action = 'consent.given'");
    expect(log.rows).toEqual([{ actor_type: 'family', entity_id: s.id, data: { source: 'link', textVersion: 1 } }]);
  });

  it('the family app asks the guardian, never the student', async () => {
    await switchOn();
    const t = await teacher();
    const s = await student(t);
    const parent = { Authorization: `Family ${await familyToken(app, t.accessToken, s.id, 'parent')}` };
    const child = { Authorization: `Family ${await familyToken(app, t.accessToken, s.id, 'student')}` };
    expect((await http().get('/family/consent').set(child)).body).toEqual({ consent: null });
    expect((await http().post('/family/consent').set(child).send({ version: 1, guardianName: NAME })).status).toBe(403);
    expect((await http().get('/family/consent').set(parent)).body.consent).toMatchObject({ version: 1, status: 'none' });
    const yes = await http().post('/family/consent').set(parent).send({ version: 1, guardianName: NAME }).expect(200);
    expect(yes.body).toMatchObject({ status: 'given', source: 'family_app' });
    expect((await http().get('/family/consent').set(parent)).body.consent.status).toBe('given');
  });

  it('the form on the teacher page needs it, and the student brings it along', async () => {
    const t = await teacher();
    const body = (extra: object = {}) => ({
      name: `Student Number ${++n}`,
      gradeYear: '1st_secondary',
      parentPhone: '01012345678',
      areaName: 'Nasr City',
      formToken: signFormToken(env.FORM_TOKEN_SECRET, t.tenantId, now - 5_000),
      ...extra,
    });
    const submit = (b: object) => http().post(`/public/t/${t.slug}/registrations`).set(from()).send(b);
    // Off: what an old page still sends is ignored.
    await submit(body({ guardianName: NAME, consentVersion: 1 })).expect(202);
    expect((await tdb.owner.query('select guardian_name, consent_version from pending_registrations')).rows).toEqual([{ guardian_name: null, consent_version: null }]);
    await tdb.owner.query('delete from pending_registrations');

    await switchOn();
    expect((await http().get(`/public/t/${t.slug}/registration-form`)).body.consent).toMatchObject({ version: 1, text: expect.stringContaining('ولي أمر') });
    expect((await submit(body())).body.error.message).toContain('guardianName');
    expect((await submit(body({ guardianName: NAME }))).body.error.message).toContain('consentVersion');
    expect((await submit(body({ guardianName: NAME, consentVersion: 7 }))).status).toBe(409);
    await submit(body({ guardianName: NAME, consentVersion: 1 })).expect(202);

    const reg = (await tdb.owner.query('select id, submitted_at from pending_registrations')).rows[0];
    now += 3_600_000;
    const r = await postCommands(app, t.accessToken, [cmd('pending_registration.convert', { id: reg.id, student: { name: 'أحمد محمد' } })]);
    expect(r.body.results[0].status).toBe('applied');
    const [row, ...rest] = await records(r.body.results[0].entityId!);
    expect(rest).toEqual([]);
    expect(row).toMatchObject({ source: 'registration', decision: 'given', guardian_name: NAME, text_version: 1, recorded_by: null });
    // Dated when it was given, not when the teacher accepted the request.
    expect(row.decided_at).toEqual(reg.submitted_at);
  });

  it('the teacher marks a signed paper, takes a consent back, and sees who is missing', async () => {
    await switchOn();
    const t = await teacher();
    const [a, b] = [await student(t, 'أحمد'), await student(t, 'منى')];
    const gone = await student(t, 'قديم');
    await tdb.owner.query("update students set status = 'inactive' where id = $1", [gone.id]);
    const record = (id: string, body: object, token = t.accessToken) => http().post(`/students/${id}/consent`).set(bearer(token)).send(body);
    const missing = async () => (await http().get('/consents/missing').set(bearer(t.accessToken))).body;
    expect(await missing()).toEqual({ asked: true, total: 2, missing: [a.id, b.id].sort() });

    const paper = await record(a.id, { decision: 'given', guardianName: NAME }).expect(200);
    expect(paper.body).toMatchObject({ asked: true, status: 'given', source: 'paper', guardianName: NAME });
    expect((await missing()).missing).toEqual([b.id]);
    now += 60_000;
    expect((await record(a.id, { decision: 'withdrawn' })).body).toMatchObject({ status: 'withdrawn', source: 'paper' });
    expect((await missing()).missing).toEqual([a.id, b.id].sort());
    // Nothing to take back.
    expect((await record(b.id, { decision: 'withdrawn' })).body.status).toBe('none');
    const rows = await records(a.id);
    expect(rows.map((r) => [r.decision, r.recorded_by])).toEqual([
      ['given', t.userId],
      ['withdrawn', t.userId],
    ]);
    expect((await record(randomUUID(), { decision: 'given' })).status).toBe(404);
    expect((await record(a.id, { decision: 'maybe' })).status).toBe(400);

    const viewer = await staffSession(app, t.accessToken, { email: `viewer${++n}@mail.com`, role: 'assistant', permissions: ['view_students'] });
    expect((await http().get(`/students/${a.id}/consent`).set(bearer(viewer))).status).toBe(200);
    expect((await record(a.id, { decision: 'given' }, viewer)).status).toBe(403);

    // Another teacher sees none of it.
    const other = await teacher();
    expect((await http().get(`/students/${a.id}/consent`).set(bearer(other.accessToken))).status).toBe(404);
    expect((await record(a.id, { decision: 'given' }, other.accessToken)).status).toBe(404);
    expect(await records(a.id)).toHaveLength(2);
  });

  it('a new text is a new version: the admin says whether everybody is asked again', async () => {
    const admin = await switchOn();
    const t = await teacher();
    const s = await student(t);
    await byLink(s.codes.parent).expect(200);
    const add = (body: object) => http().post('/admin/consent/texts').set(bearer(admin)).send({ reason: 'تعديل', ...body });
    const status = async () => (await http().get(`/students/${s.id}/consent`).set(bearer(t.accessToken))).body.status;

    // A corrected word: who agreed before stays agreed, and new guardians read the new text.
    const r = await add({ text: TEXT_2, askAgain: false }).expect(201);
    expect(r.body).toMatchObject({ asked: true, version: 2, acceptedFrom: 1, text: TEXT_2 });
    expect(r.body.texts.map((x: { version: number }) => x.version)).toEqual([2, 1]);
    expect(await status()).toBe('given');
    expect((await add({ text: TEXT_2, askAgain: true })).body.error.code).toBe('no_change');

    // The use of the data changed: everybody is asked again, and the old record stays.
    await add({ text: `${TEXT_2} وزيادة.`, askAgain: true }).expect(201);
    expect(await status()).toBe('none');
    now += 60_000;
    expect((await byLink(s.codes.parent, { version: 1, guardianName: NAME })).status).toBe(409);
    await byLink(s.codes.parent, { version: 3, guardianName: NAME }).expect(200);
    expect((await records(s.id)).map((x) => x.text_version)).toEqual([1, 3]);

    const page = await http().get('/admin/consent').set(bearer(admin)).expect(200);
    expect(page.body.history.map((h: { action: string }) => h.action)).toEqual(['admin.consent_text_added', 'admin.consent_text_added', 'admin.consent_switched']);
    expect(page.body.history[0].by).toMatch(/@admin\.test$/);
    expect((await http().get('/public/consent')).body).toEqual({ version: 3, text: `${TEXT_2} وزيادة.` });

    for (const bad of [{ text: 'قصير', askAgain: false }, { text: TEXT_2 }, { text: TEXT_2, askAgain: false, reason: '' }]) expect((await add(bad)).status).toBe(400);
    expect((await http().put('/admin/consent').set(bearer(admin)).send({ asked: true, reason: 'x' })).body.error.code).toBe('no_change');
    expect((await http().get('/admin/consent').set(bearer(t.accessToken))).status).toBe(401);
  });

  it('the records and the texts are only ever added to', async () => {
    await switchOn();
    const t = await teacher();
    const s = await student(t);
    await byLink(s.codes.parent).expect(200);
    for (const q of [
      "update guardian_consents set decision = 'withdrawn'",
      'delete from guardian_consents',
      "update consent_texts set body = 'x'",
      'delete from consent_texts',
      'delete from consent_settings',
    ]) {
      await expect(tdb.app.query(q)).rejects.toThrow(/permission denied/);
    }
    // Without the admin's context the switch does not move.
    expect((await tdb.app.query('update consent_settings set asked = false')).rowCount).toBe(0);
    await expect(tdb.app.query("insert into consent_texts (version, body) values (9, repeat('x', 100))")).rejects.toThrow(/row-level security/);
  });
});
