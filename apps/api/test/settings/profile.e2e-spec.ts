import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

describe('teacher profile, slug and links', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const http = () => request(app.getHttpServer());
  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const profile = (t: string) => http().get('/profile').set(bearer(t));
  async function cashierSession(ownerToken: string): Promise<string> {
    const created = await http().post('/staff').set(bearer(ownerToken)).send({ email: 'cash@mail.com', displayName: 'C', role: 'cashier' });
    expect(created.status).toBe(201);
    const initial = created.body.initialPassword;
    const l = await http().post('/auth/login').send({ email: 'cash@mail.com', password: initial });
    await http()
      .post('/auth/change-password')
      .set(bearer(l.body.accessToken))
      .send({ currentPassword: initial, newPassword: 'newsecret123', refreshToken: l.body.refreshToken })
      .expect(204);
    return (await http().post('/auth/refresh').send({ refreshToken: l.body.refreshToken })).body.accessToken;
  }

  it('a fresh signup has the default profile (Egypt billing defaults) and no links', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const r = await profile(a.accessToken);
    expect(r.status).toBe(200);
    expect(r.body).toEqual({
      displayName: 'Teacher',
      honorific: 'ustaz',
      gender: 'male',
      subjects: [],
      gradesTaught: [],
      timezone: 'Africa/Cairo',
      currency: 'EGP',
      contactPhone: null,
      payWallet: null,
      payInstapay: null,
      slogan: null,
      bio: null,
      registrationOpen: true,
      accent: 'green',
      pageShowSchedule: true,
      logoVersion: null,
      coverVersion: null,
      dailySummaryEnabled: true,
      dailySummaryHour: 21,
      quietHoursStart: null,
      quietHoursEnd: null,
      feeReminders: false,
      slug: null,
      billing: {
        mode: 'monthly',
        billDay: 25,
        halfMonthThreshold: 15,
        graceDays: 5,
        siblingDiscountPercent: '50.00',
        exemptionReasons: [{ key: 'father_deceased', label: 'الأب متوفى' }],
      },
      links: [],
    });
    expect((await http().get('/profile')).status).toBe(401);
    const feed = await http().get('/sync/changes?after=0').set(bearer(a.accessToken));
    expect(feed.body.changes).toEqual([
      expect.objectContaining({ entity: 'teacher_profiles', id: a.tenantId, op: 'upsert', data: expect.objectContaining({ displayName: 'Teacher' }) }),
      expect.objectContaining({ entity: 'tenant_billing_summary', id: a.tenantId, op: 'upsert', data: expect.objectContaining({ status: 'trial' }) }),
    ]);
  });

  it('profile.patch applies, audits billing changes with before/after, and bumps the feed', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const c = cmd('profile.patch', { fields: { honorific: 'miss', gender: 'female', billDay: 1, subjects: ['math'], gradesTaught: ['1st_secondary'] } });
    const r = await postCommands(app, a.accessToken, [c]);
    expect(r.body.results).toEqual([{ commandId: c.commandId, status: 'applied', entityId: a.tenantId }]);
    const p = (await profile(a.accessToken)).body;
    expect(p).toMatchObject({ honorific: 'miss', gender: 'female', subjects: ['math'], gradesTaught: ['1st_secondary'] });
    expect(p.billing.billDay).toBe(1);
    const audit = await tdb.owner.query("select data from audit_log where tenant_id=$1 and action='settings.billing_rules_changed'", [a.tenantId]);
    expect(audit.rows).toHaveLength(1);
    expect(audit.rows[0].data).toEqual({ before: { billDay: 25 }, after: { billDay: 1 } });

    // a non-billing patch writes no billing audit; a no-op patch bumps no seq
    const before = (await postCommands(app, a.accessToken, [cmd('profile.patch', { fields: { slogan: 'hi' } })])).body.seq;
    const again = await postCommands(app, a.accessToken, [cmd('profile.patch', { fields: { slogan: 'hi' } })]);
    expect(again.body.seq).toBe(before);
    expect((await tdb.owner.query("select 1 from audit_log where action='settings.billing_rules_changed'")).rowCount).toBe(1);
  });

  it('profile.patch: a title typed into displayName is taken off; a title word becomes the honorific unless the patch sets one', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const patch = async (fields: Record<string, unknown>) => {
      const r = await postCommands(app, a.accessToken, [cmd('profile.patch', { fields })]);
      expect(r.body.results[0]).toMatchObject({ status: 'applied' });
      return (await profile(a.accessToken)).body;
    };
    // the bare abbreviation is dropped and decides nothing
    expect(await patch({ displayName: 'أ. سامي عبد الله' })).toMatchObject({ displayName: 'سامي عبد الله', honorific: 'ustaz', gender: 'male' });
    // a title word is adopted, with its gender
    expect(await patch({ displayName: 'ميس منى' })).toMatchObject({ displayName: 'منى', honorific: 'miss', gender: 'female' });
    expect(await patch({ displayName: 'Mr Ahmed' })).toMatchObject({ displayName: 'Ahmed', honorific: 'mister', gender: 'male' });
    // an explicit honorific in the same patch wins; the typed title is still not stored in the name
    expect(await patch({ displayName: 'مستر أحمد', honorific: 'ustaz' })).toMatchObject({ displayName: 'أحمد', honorific: 'ustaz', gender: 'male' });
    // a plain name changes nothing else
    expect(await patch({ displayName: 'مسعود علي' })).toMatchObject({ displayName: 'مسعود علي', honorific: 'ustaz' });
  });

  it('profile.patch rejects invalid values', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const bad = [
      { billDay: 29 },
      { billDay: 0 },
      { honorific: 'miss' }, // gender still male
      { gender: 'female' },
      { timezone: 'Mars/Base' },
      { graceDays: 28 },
      { siblingDiscountPercent: 101 },
      { siblingDiscountPercent: 12.345 },
      { siblingDiscountPercent: 1e-7 },
      { gradesTaught: ['13th_grade'] },
      { contactPhone: '0131234567' },
      { exemptionReasons: [{ key: 'a', label: 'x' }, { key: 'a', label: 'y' }] },
      { exemptionReasons: [{ key: 'Bad Key', label: 'x' }] },
      { billingMode: 'weekly' },
      {},
    ];
    const r = await postCommands(app, a.accessToken, bad.map((fields) => cmd('profile.patch', { fields })));
    expect(r.body.results.map((x) => [x.status, x.code])).toEqual(bad.map(() => ['rejected', 'validation_failed']));
    const ok = await postCommands(app, a.accessToken, [
      cmd('profile.patch', { fields: { contactPhone: '+20 101 234 5678', timezone: 'Africa/Cairo', siblingDiscountPercent: 12.5, billingMode: 'per_session' } }),
    ]);
    expect(ok.body.results[0].status).toBe('applied');
    const p = (await profile(a.accessToken)).body;
    expect(p.contactPhone).toBe('01012345678');
    expect(p.billing).toMatchObject({ mode: 'per_session', siblingDiscountPercent: '12.50' });
  });

  it('a cashier cannot patch the profile or links (forbidden) but can read it', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const t = await cashierSession(a.accessToken);
    const r = await postCommands(app, t, [
      cmd('profile.patch', { fields: { billDay: 2 } }),
      cmd('teacher_link.set', { platform: 'youtube', url: 'https://y.com/x' }),
      cmd('teacher_link.delete', { platform: 'youtube' }),
    ]);
    expect(r.body.results.map((x) => [x.status, x.code])).toEqual(Array(3).fill(['rejected', 'forbidden']));
    expect((await profile(t)).status).toBe(200);
    expect((await http().put('/profile/slug').set(bearer(t)).send({ slug: 'cash-slug' })).status).toBe(403);
  });

  it('teacher_link.set upserts per platform (same id), validates https; delete leaves a tombstone', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const r1 = await postCommands(app, a.accessToken, [cmd('teacher_link.set', { platform: 'youtube', url: 'https://youtube.com/a', sortOrder: 2 })]);
    const id = r1.body.results[0].entityId as string;
    expect(r1.body.results[0].status).toBe('applied');
    const r2 = await postCommands(app, a.accessToken, [cmd('teacher_link.set', { platform: 'youtube', url: 'https://youtube.com/b' })]);
    expect(r2.body.results[0].entityId).toBe(id);
    const rows = await tdb.owner.query('select id, url, sort_order from teacher_links where tenant_id=$1', [a.tenantId]);
    expect(rows.rows).toEqual([{ id, url: 'https://youtube.com/b', sort_order: 2 }]);
    expect((await profile(a.accessToken)).body.links).toEqual([{ id, platform: 'youtube', url: 'https://youtube.com/b', sortOrder: 2 }]);

    const bad = await postCommands(app, a.accessToken, [
      cmd('teacher_link.set', { platform: 'youtube', url: 'http://youtube.com/a' }),
      cmd('teacher_link.set', { platform: 'myspace', url: 'https://m.com' }),
      cmd('teacher_link.set', { platform: 'x', url: 'https://' }),
    ]);
    expect(bad.body.results.map((x) => x.code)).toEqual(Array(3).fill('validation_failed'));

    const del = await postCommands(app, a.accessToken, [cmd('teacher_link.delete', { platform: 'youtube' }), cmd('teacher_link.delete', { platform: 'youtube' })]);
    expect(del.body.results.map((x) => [x.status, x.code, x.entityId])).toEqual([
      ['applied', undefined, id],
      ['rejected', 'not_found', undefined],
    ]);
    const feed = await http().get('/sync/changes?after=0').set(bearer(a.accessToken));
    expect(feed.body.changes.find((c: { entity: string }) => c.entity === 'teacher_links')).toMatchObject({ id, op: 'delete', data: null });
    const audit = await tdb.owner.query("select data from audit_log where action = 'teacher_link.deleted' and entity_id = $1", [id]);
    expect(audit.rows).toEqual([{ data: { before: { id, platform: 'youtube', url: 'https://youtube.com/b', sortOrder: 2 } } }]);
  });

  it('PUT /profile/slug: set, taken -> 409, reserved/invalid -> 400, audited', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    const ok = await http().put('/profile/slug').set(bearer(a.accessToken)).send({ slug: 'mr-ahmed' });
    expect(ok.status).toBe(200);
    expect(ok.body).toEqual({ slug: 'mr-ahmed' });
    expect((await profile(a.accessToken)).body.slug).toBe('mr-ahmed');
    expect((await tdb.owner.query("select 1 from audit_log where tenant_id=$1 and action='settings.slug_changed'", [a.tenantId])).rowCount).toBe(1);

    const taken = await http().put('/profile/slug').set(bearer(b.accessToken)).send({ slug: 'mr-ahmed' });
    expect(taken.status).toBe(409);
    expect(taken.body.error.code).toBe('slug_taken');
    expect((await http().put('/profile/slug').set(bearer(b.accessToken)).send({ slug: 'MR-AHMED' })).status).toBe(400);

    for (const slug of ['admin', 'a', '-ab', 'ab-', 'has space', 'x'.repeat(33), 'mudarris', 123, undefined]) {
      const r = await http().put('/profile/slug').set(bearer(b.accessToken)).send({ slug });
      expect([slug, r.status, r.body.error.code]).toEqual([slug, 400, 'validation_failed']);
    }
    expect((await http().put('/profile/slug').send({ slug: 'free-one' })).status).toBe(401);
  });

  it('where the fees are sent: the owner only, in one stored form, audited, read by parents and in the log', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const patch = async (token: string, fields: object) => (await postCommands(app, token, [cmd('profile.patch', { fields })])).body.results[0];
    expect(await patch(a.accessToken, { payWallet: '+20 101 234 5678', payInstapay: ' Ahmed ' })).toMatchObject({ status: 'applied' });
    expect((await profile(a.accessToken)).body).toMatchObject({ payWallet: '01012345678', payInstapay: 'ahmed@instapay' });
    for (const bad of [{ payWallet: '0221234567' }, { payInstapay: 'https://evil.example/x' }, { payInstapay: 'أحمد' }, { payInstapay: '12345' }]) {
      expect(await patch(a.accessToken, bad)).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    }

    // Whoever may change every other setting may not change this one, not even together with another.
    const manager = await staffSession(app, a.accessToken, { email: 'm@mail.com', role: 'supervisor' });
    expect(await patch(manager, { slogan: 'x' })).toMatchObject({ status: 'applied' });
    for (const fields of [{ payWallet: '01112345678' }, { payInstapay: null }, { slogan: 'y', payWallet: '01112345678' }]) {
      expect(await patch(manager, fields)).toMatchObject({ status: 'rejected', code: 'forbidden' });
    }
    expect((await profile(a.accessToken)).body).toMatchObject({ slogan: 'x', payWallet: '01012345678', payInstapay: 'ahmed@instapay' });

    // Clearing one keeps the other; the same again is no change.
    expect(await patch(a.accessToken, { payInstapay: null })).toMatchObject({ status: 'applied' });
    expect(await patch(a.accessToken, { payWallet: '01012345678' })).toMatchObject({ status: 'applied' });
    const log = await tdb.owner.query("select data from audit_log where action = 'settings.pay_to_changed' order by at");
    expect(log.rows.map((r) => r.data)).toEqual([
      { before: { wallet: null, instapay: null }, after: { wallet: '01012345678', instapay: 'ahmed@instapay' } },
      { before: { wallet: '01012345678', instapay: 'ahmed@instapay' }, after: { wallet: '01012345678', instapay: null } },
    ]);
    const { items } = (await http().get('/activity?topic=settings').set(bearer(a.accessToken))).body;
    expect(items[0]).toMatchObject({ action: 'settings.pay_to_changed', from: '01012345678، ahmed@instapay', to: '01012345678' });
  });

  it('profile data is tenant-isolated', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    await postCommands(app, a.accessToken, [cmd('profile.patch', { fields: { slogan: 'only A' } })]);
    expect((await profile(b.accessToken)).body.slogan).toBeNull();
    // cannot invent another tenant's id: handler ignores payload ids
    const r = await postCommands(app, b.accessToken, [cmd('profile.patch', { id: randomUUID(), fields: { slogan: 'x' } })]);
    expect(r.body.results[0].code).toBe('validation_failed');
  });
});
