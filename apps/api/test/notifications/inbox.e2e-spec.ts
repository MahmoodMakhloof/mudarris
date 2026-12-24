import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { FAMILY_KINDS, PARENT_KINDS } from '../../src/notifications/kinds';
import { PUSH_SENDER } from '../../src/notifications/push/push-sender';
import { PushWorker } from '../../src/notifications/push-worker';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import type { FakePushSender } from '../support/fakes';
import { familyGet, familyToken } from '../support/family';
import { currentCairoMonth, seedBillableStudent } from '../support/money';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

/** Tenant-local (Africa/Cairo, the signup default) date today. */
function cairoToday(): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
}

/** Phase 2d Task 7: push-token registration, mute preferences, family and staff inboxes, seen marks. */
describe('notification inboxes, devices and preferences', () => {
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
  const fam = (token: string) => ({ Authorization: `Family ${token}` });
  const bearer = (token: string) => ({ Authorization: `Bearer ${token}` });
  const applied = async (token: string, type: string, payload: object) => {
    const r = (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
    expect(r).toMatchObject({ status: 'applied' });
    return r;
  };

  /** The device id behind the student's (only live) `scope` code. */
  const deviceOf = async (studentId: string, scope: 'parent' | 'student'): Promise<string> =>
    (
      await tdb.owner.query(
        `select d.id from family_devices d join access_codes c on c.id = d.access_code_id and c.tenant_id = d.tenant_id
          where c.student_id = $1 and c.scope = $2 and c.active and d.revoked_at is null`,
        [studentId, scope],
      )
    ).rows[0].id;

  /** A teacher, a billable student with a parent and a student device. */
  async function world(email = 'owner@mail.com') {
    const t = await signupTeacher(app, email);
    const s = await seedBillableStudent(app, t.accessToken, { price: '250.00' });
    const parent = await familyToken(app, t.accessToken, s.studentId, 'parent');
    const student = await familyToken(app, t.accessToken, s.studentId, 'student');
    return { t, ...s, parent, student, parentDev: await deviceOf(s.studentId, 'parent'), studentDev: await deviceOf(s.studentId, 'student') };
  }

  /** A raw family notification (owner), created `secondsAgo` before now. */
  async function rawFamily(
    tenantId: string,
    studentId: string,
    opts: { kind?: string; audience?: 'parent' | 'student' | 'both'; money?: boolean; secondsAgo?: number } = {},
  ): Promise<string> {
    const id = randomUUID();
    await tdb.owner.query(
      `insert into notifications(id, tenant_id, recipient, student_id, audience, kind, title, body, data, contains_money, dedupe_key, created_at)
       values ($1, $2, 'family', $3, $4, $5, 'title', 'body', $6, $7, $8, now() - make_interval(secs => $9))`,
      [id, tenantId, studentId, opts.audience ?? 'both', opts.kind ?? 'attendance_present', JSON.stringify({ studentId }), opts.money ?? false, `k|${id}`, opts.secondsAgo ?? 0],
    );
    return id;
  }
  async function rawStaff(tenantId: string, secondsAgo = 0): Promise<string> {
    const id = randomUUID();
    await tdb.owner.query(
      `insert into notifications(id, tenant_id, recipient, permission, kind, title, body, data, dedupe_key, created_at)
       values ($1, $2, 'staff', 'view_students', 'pending_registration', 'title', 'body', $3, $4, now() - make_interval(secs => $5))`,
      [id, tenantId, JSON.stringify({ registrationId: id }), `pending_registration|${id}`, secondsAgo],
    );
    return id;
  }
  const userIdOf = async (email: string): Promise<string> => (await tdb.owner.query('select id from staff_users where email = $1', [email])).rows[0].id;
  const staffDevices = async () => (await tdb.owner.query('select user_id, push_token, device_name from staff_devices order by push_token')).rows;

  describe('family list (Review Focus 3, read side)', () => {
    it('student scope never lists payment_recorded or a parent-only daily summary; the parent does, with the amount in the body', async () => {
      const w = await world();
      expect((await http().put('/family/push-token').set(fam(w.parent)).send({ token: 'tok-parent' })).status).toBe(204);
      expect((await http().put('/family/push-token').set(fam(w.student)).send({ token: 'tok-student' })).status).toBe(204);
      await applied(w.t.accessToken, 'payment.record', { studentId: w.studentId, month: currentCairoMonth(), amount: '250.00' });
      const pay = (await tdb.owner.query("select id from notifications where kind = 'payment_recorded'")).rows[0].id as string;
      expect((await tdb.owner.query('select device_id from notification_deliveries')).rows).toEqual([{ device_id: w.parentDev }]);
      const summary = await rawFamily(w.t.tenantId, w.studentId, { kind: 'daily_summary', audience: 'parent', money: true });

      const s = await familyGet(app, w.student, '/family/notifications');
      expect(s.status).toBe(200);
      expect(s.body).toEqual({ items: [], unseen: 0, next: null });
      const p = await familyGet(app, w.parent, '/family/notifications');
      expect(p.status).toBe(200);
      expect(p.body.items.map((i: { id: string }) => i.id).sort()).toEqual([pay, summary].sort());
      const payItem = p.body.items.find((i: { id: string }) => i.id === pay);
      expect(payItem).toMatchObject({ kind: 'payment_recorded', seen: false, data: { studentId: w.studentId } });
      expect(Object.keys(payItem).sort()).toEqual(['body', 'createdAt', 'data', 'id', 'kind', 'seen', 'title']);
      expect(payItem.body).toContain('250 ج.م');
      expect(p.body.unseen).toBe(2);

      // Seen marks and cursors only accept visible rows.
      const seenS = await http().post('/family/notifications/seen').set(fam(w.student)).send({ upTo: pay });
      expect([seenS.status, seenS.body.error?.code]).toEqual([404, 'not_found']);
      expect((await familyGet(app, w.student, `/family/notifications?before=${pay}`)).body.error?.code).toBe('validation_failed');
    });

    it("another tenant's or another student's notification id → 404 on seen, 400 as a cursor", async () => {
      const w = await world();
      const other = await world('other@mail.com');
      const sibling = randomUUID();
      await applied(w.t.accessToken, 'student.create', { id: sibling, cardCode: 'SXBB2345', name: 'Sib', groupId: w.groupId, joinDate: '2025-01-01' });
      const foreign = [await rawFamily(other.t.tenantId, other.studentId), await rawFamily(w.t.tenantId, sibling), randomUUID()];
      const bodies = new Set<string>();
      for (const id of foreign) {
        const r = await http().post('/family/notifications/seen').set(fam(w.parent)).send({ upTo: id });
        expect([r.status, r.body.error?.code]).toEqual([404, 'not_found']);
        bodies.add(r.text);
        const c = await familyGet(app, w.parent, `/family/notifications?before=${id}`);
        expect([c.status, c.body.error?.code]).toEqual([400, 'validation_failed']);
      }
      expect(bodies.size).toBe(1);
      expect((await http().post('/family/notifications/seen').set(fam(w.parent)).send({ upTo: 'nope' })).status).toBe(400);
    });

    it('pagination: 35 rows → 30 + next, then 5 + next null; newest first; strict query', async () => {
      const w = await world();
      const ids: string[] = [];
      for (let i = 0; i < 35; i++) ids.push(await rawFamily(w.t.tenantId, w.studentId, { secondsAgo: 100 - i }));
      const newestFirst = [...ids].reverse();
      const p1 = await familyGet(app, w.parent, '/family/notifications');
      expect(p1.body.items.map((i: { id: string }) => i.id)).toEqual(newestFirst.slice(0, 30));
      expect(p1.body.next).toBe(newestFirst[29]);
      expect(p1.body.unseen).toBe(35);
      const p2 = await familyGet(app, w.parent, `/family/notifications?before=${p1.body.next}`);
      expect(p2.body.items.map((i: { id: string }) => i.id)).toEqual(newestFirst.slice(30));
      expect(p2.body.next).toBeNull();
      const small = await familyGet(app, w.parent, '/family/notifications?limit=5');
      expect(small.body.items).toHaveLength(5);
      expect(small.body.next).toBe(newestFirst[4]);
      for (const q of ['limit=0', 'limit=51', 'limit=x', `studentId=${w.studentId}`, 'before=nope']) {
        const r = await familyGet(app, w.parent, `/family/notifications?${q}`);
        expect(`${q} ${r.status} ${r.body.error?.code}`).toBe(`${q} 400 validation_failed`);
      }
      expect((await familyGet(app, w.parent, '/family/notification-preferences?x=1')).status).toBe(400);
    });

    it('seen is monotonic: unseen drops, an older upTo never raises it back', async () => {
      const w = await world();
      const ids: string[] = [];
      for (let i = 0; i < 5; i++) ids.push(await rawFamily(w.t.tenantId, w.studentId, { secondsAgo: 10 - i }));
      const seen = (upTo: string) => http().post('/family/notifications/seen').set(fam(w.parent)).send({ upTo });
      const list = () => familyGet(app, w.parent, '/family/notifications');
      expect((await seen(ids[2])).status).toBe(204);
      let l = await list();
      expect(l.body.unseen).toBe(2);
      expect(l.body.items.map((i: { seen: boolean }) => i.seen)).toEqual([false, false, true, true, true]);
      expect((await seen(ids[0])).status).toBe(204);
      expect((await list()).body.unseen).toBe(2);
      expect((await seen(ids[4])).status).toBe(204);
      l = await list();
      expect(l.body.unseen).toBe(0);
      expect(l.body.items.every((i: { seen: boolean }) => i.seen)).toBe(true);
      // The seen mark is per device: the student device still has everything unseen.
      expect((await familyGet(app, w.student, '/family/notifications')).body.unseen).toBe(5);
      expect((await http().post('/family/notifications/seen').set(fam(w.parent)).send({ upTo: ids[0], x: 1 })).status).toBe(400);
    });
  });

  describe('family preferences', () => {
    it('GET defaults; student available excludes the money kinds', async () => {
      const w = await world();
      expect((await familyGet(app, w.parent, '/family/notification-preferences')).body).toEqual({ mutedKinds: [], available: [...FAMILY_KINDS] });
      expect((await familyGet(app, w.student, '/family/notification-preferences')).body).toEqual({
        mutedKinds: [],
        available: FAMILY_KINDS.filter((k) => !PARENT_KINDS.includes(k)),
      });
    });

    it('muting homework: the next homework notification has no delivery for that device but is still listed', async () => {
      const w = await world();
      for (const [tok, push] of [[w.parent, 'tok-p'], [w.student, 'tok-s']]) {
        expect((await http().put('/family/push-token').set(fam(tok)).send({ token: push })).status).toBe(204);
      }
      const put = await http().put('/family/notification-preferences').set(fam(w.parent)).send({ mutedKinds: ['homework'] });
      expect(put.status).toBe(200);
      expect(put.body).toEqual({ mutedKinds: ['homework'], available: [...FAMILY_KINDS] });
      expect((await familyGet(app, w.parent, '/family/notification-preferences')).body.mutedKinds).toEqual(['homework']);

      await applied(w.t.accessToken, 'homework.mark', { studentId: w.studentId, groupId: w.groupId, date: cairoToday(), status: 'done' });
      const n = (await tdb.owner.query("select id from notifications where kind = 'homework'")).rows;
      expect(n).toHaveLength(1);
      expect((await tdb.owner.query('select device_id from notification_deliveries')).rows).toEqual([{ device_id: w.studentDev }]);
      expect((await familyGet(app, w.parent, '/family/notifications')).body.items.map((i: { id: string }) => i.id)).toEqual([n[0].id]);
    });

    it('validation: unknown kind, duplicates, a staff kind, extra keys, and a student muting payment_recorded → 400', async () => {
      const w = await world();
      const put = (tok: string, body: object) => http().put('/family/notification-preferences').set(fam(tok)).send(body);
      for (const body of [{ mutedKinds: ['nope'] }, { mutedKinds: ['homework', 'homework'] }, { mutedKinds: ['pending_registration'] }, { mutedKinds: ['homework'], x: 1 }, {}, { mutedKinds: 'homework' }]) {
        const r = await put(w.parent, body);
        expect(`${JSON.stringify(body)} ${r.status} ${r.body.error?.code}`).toBe(`${JSON.stringify(body)} 400 validation_failed`);
      }
      const s = await put(w.student, { mutedKinds: ['payment_recorded'] });
      expect([s.status, s.body.error?.code]).toEqual([400, 'validation_failed']);
      expect((await put(w.parent, { mutedKinds: [...FAMILY_KINDS] })).status).toBe(200);
      expect((await put(w.parent, { mutedKinds: [] })).body.mutedKinds).toEqual([]);
    });
  });

  describe('family push token', () => {
    it('PUT sets the token (no ETag), never clears it from other devices; DELETE clears only this device', async () => {
      const w = await world();
      const tok = 'shared-fcm-token';
      const a = await http().put('/family/push-token').set(fam(w.parent)).send({ token: tok });
      expect(a.status).toBe(204);
      expect(a.headers.etag).toBeUndefined();
      expect((await http().put('/family/push-token').set(fam(w.student)).send({ token: tok })).status).toBe(204);
      const tokens = async () => (await tdb.owner.query('select id, push_token from family_devices order by id')).rows;
      expect((await tokens()).map((r) => r.push_token)).toEqual([tok, tok]);
      const d = await http().delete('/family/push-token').set(fam(w.student));
      expect(d.status).toBe(204);
      expect(d.headers.etag).toBeUndefined();
      expect(Object.fromEntries((await tokens()).map((r) => [r.id, r.push_token]))).toEqual({ [w.parentDev]: tok, [w.studentDev]: null });
      for (const body of [{ token: '' }, { token: 'x'.repeat(4097) }, {}, { token: 5 }, { token: 't', x: 1 }]) {
        expect((await http().put('/family/push-token').set(fam(w.parent)).send(body)).status).toBe(400);
      }
    });
  });

  describe('Phase 2e rules on the new family routes', () => {
    it('GET /family/notifications: ETag + 304; the ETag changes with seen and preferences; a revoked device gets 401 not 304', async () => {
      const w = await world();
      const id = await rawFamily(w.t.tenantId, w.studentId);
      const first = await familyGet(app, w.parent, '/family/notifications');
      expect(first.headers.etag).toMatch(/^"f1\./);
      expect((await familyGet(app, w.parent, '/family/notifications', { 'If-None-Match': first.headers.etag })).status).toBe(304);
      expect((await http().post('/family/notifications/seen').set(fam(w.parent)).send({ upTo: id })).status).toBe(204);
      const after = await familyGet(app, w.parent, '/family/notifications', { 'If-None-Match': first.headers.etag });
      expect(after.status).toBe(200);
      expect(after.headers.etag).not.toBe(first.headers.etag);

      const pref = await familyGet(app, w.parent, '/family/notification-preferences');
      expect(pref.headers.etag).toMatch(/^"f1\./);
      expect((await familyGet(app, w.parent, '/family/notification-preferences', { 'If-None-Match': pref.headers.etag })).status).toBe(304);
      await http().put('/family/notification-preferences').set(fam(w.parent)).send({ mutedKinds: ['exam_result'] });
      expect((await familyGet(app, w.parent, '/family/notification-preferences', { 'If-None-Match': pref.headers.etag })).status).toBe(200);

      expect((await http().delete(`/students/${w.studentId}/devices/${w.parentDev}`).set(bearer(w.t.accessToken))).status).toBe(204);
      const revoked = await familyGet(app, w.parent, '/family/notifications', { 'If-None-Match': after.headers.etag });
      expect([revoked.status, revoked.body.error?.code]).toEqual([401, 'unauthorized']);
      expect((await http().put('/family/push-token').set(fam(w.parent)).send({ token: 't' })).status).toBe(401);
    });

    it('the 31st family write in a minute → 429 rate_limited', async () => {
      const w = await world();
      for (let i = 0; i < 30; i++) expect((await http().put('/family/push-token').set(fam(w.parent)).send({ token: `t${i}` })).status).toBe(204);
      const r = await http().post('/family/notifications/seen').set(fam(w.parent)).send({ upTo: randomUUID() });
      expect([r.status, r.body.error?.code]).toEqual([429, 'rate_limited']);
      // Reads are on the separate 120/min budget: still fine.
      expect((await familyGet(app, w.parent, '/family/notifications')).status).toBe(200);
      // Another device has its own write budget.
      expect((await http().put('/family/push-token').set(fam(w.student)).send({ token: 'x' })).status).toBe(204);
    });

    it('a staff JWT on /family/* → 401; a family token on /alerts and /devices → 401', async () => {
      const w = await world();
      for (const [method, path] of [['get', '/family/notifications'], ['get', '/family/notification-preferences'], ['put', '/family/push-token'], ['delete', '/family/push-token'], ['put', '/family/notification-preferences'], ['post', '/family/notifications/seen']] as const) {
        const r = await http()[method](path).set(bearer(w.t.accessToken)).send({});
        expect(`${method} ${path} ${r.status}`).toBe(`${method} ${path} 401`);
      }
      for (const [method, path] of [['get', '/alerts'], ['post', '/alerts/seen'], ['put', '/devices/push-token'], ['delete', '/devices/push-token']] as const) {
        const r = await http()[method](path).set(fam(w.parent)).send({});
        expect(`${method} ${path} ${r.status}`).toBe(`${method} ${path} 401`);
      }
    });
  });

  describe('staff alerts', () => {
    it('owner sees pending_registration; a cashier without view_students does not; a preset cashier does', async () => {
      const t = await signupTeacher(app, 'owner@mail.com');
      const custom = await staffSession(app, t.accessToken, { email: 'cash@mail.com', role: 'cashier', permissions: ['collect_payments', 'view_payments'] });
      const preset = await staffSession(app, t.accessToken, { email: 'cash2@mail.com', role: 'cashier' });
      const other = await signupTeacher(app, 'other@mail.com');
      await rawStaff(other.tenantId);
      const id = await rawStaff(t.tenantId);
      const alerts = (tok: string, q = '') => http().get(`/alerts${q}`).set(bearer(tok));
      const owner = await alerts(t.accessToken);
      expect(owner.status).toBe(200);
      expect(owner.body).toMatchObject({ unseen: 1, next: null });
      expect(owner.body.items.map((i: { id: string }) => i.id)).toEqual([id]);
      expect(Object.keys(owner.body.items[0]).sort()).toEqual(['body', 'createdAt', 'data', 'id', 'kind', 'seen', 'title']);
      expect((await alerts(custom)).body).toEqual({ items: [], unseen: 0, next: null });
      expect((await alerts(preset)).body.items.map((i: { id: string }) => i.id)).toEqual([id]);

      const seen = (tok: string, upTo: string) => http().post('/alerts/seen').set(bearer(tok)).send({ upTo });
      expect((await seen(custom, id)).status).toBe(404);
      expect((await seen(t.accessToken, randomUUID())).status).toBe(404);
      expect((await seen(t.accessToken, id)).status).toBe(204);
      expect((await alerts(t.accessToken)).body).toMatchObject({ unseen: 0, items: [{ id, seen: true }] });
      expect((await alerts(preset)).body.unseen).toBe(1);
      for (const q of ['?limit=0', '?x=1', `?before=${randomUUID()}`]) expect((await alerts(t.accessToken, q)).status).toBe(400);
    });

    it('staff alerts paginate 30 + next, then the rest; seen is monotonic', async () => {
      const t = await signupTeacher(app, 'owner@mail.com');
      const ids: string[] = [];
      for (let i = 0; i < 35; i++) ids.push(await rawStaff(t.tenantId, 100 - i));
      const newestFirst = [...ids].reverse();
      const p1 = await http().get('/alerts').set(bearer(t.accessToken));
      expect(p1.body.items.map((i: { id: string }) => i.id)).toEqual(newestFirst.slice(0, 30));
      expect(p1.body.next).toBe(newestFirst[29]);
      const p2 = await http().get(`/alerts?before=${p1.body.next}`).set(bearer(t.accessToken));
      expect(p2.body).toMatchObject({ next: null });
      expect(p2.body.items).toHaveLength(5);
      await http().post('/alerts/seen').set(bearer(t.accessToken)).send({ upTo: newestFirst[10] });
      await http().post('/alerts/seen').set(bearer(t.accessToken)).send({ upTo: newestFirst[20] });
      expect((await http().get('/alerts').set(bearer(t.accessToken))).body.unseen).toBe(10);
    });
  });

  describe('staff devices', () => {
    it('PUT twice with the same token by two users → one row, owned by the second; DELETE removes only own rows', async () => {
      const t = await signupTeacher(app, 'owner@mail.com');
      const asst = await staffSession(app, t.accessToken, { email: 'asst@mail.com', role: 'assistant' });
      const put = (tok: string, body: object) => http().put('/devices/push-token').set(bearer(tok)).send(body);
      expect((await put(t.accessToken, { token: 'fcm-1', platform: 'android', deviceName: 'Owner phone' })).status).toBe(204);
      expect(await staffDevices()).toEqual([{ user_id: t.userId, push_token: 'fcm-1', device_name: 'Owner phone' }]);
      expect((await put(asst, { token: 'fcm-1', platform: 'android' })).status).toBe(204);
      const asstId = await userIdOf('asst@mail.com');
      expect(await staffDevices()).toEqual([{ user_id: asstId, push_token: 'fcm-1', device_name: null }]);

      const del = (tok: string, token: string) => http().delete('/devices/push-token').set(bearer(tok)).send({ token });
      expect((await del(t.accessToken, 'fcm-1')).status).toBe(204);
      expect(await staffDevices()).toHaveLength(1);
      expect((await del(asst, 'unknown')).status).toBe(204);
      expect((await del(asst, 'fcm-1')).status).toBe(204);
      expect(await staffDevices()).toEqual([]);

      for (const body of [{ token: 'x' }, { token: 'x', platform: 'ios' }, { token: '', platform: 'android' }, { token: 'x', platform: 'android', deviceName: 'd'.repeat(101) }, { token: 'x', platform: 'android', y: 1 }]) {
        expect([JSON.stringify(body), (await put(t.accessToken, body)).status]).toEqual([JSON.stringify(body), 400]);
      }
    });

    it("I2: a token moving to another user is a fresh row: the old user's pending delivery is skipped, never sent to the new user", async () => {
      const t = await signupTeacher(app, 'owner@mail.com');
      const asst = await staffSession(app, t.accessToken, { email: 'asst@mail.com', role: 'assistant' });
      const put = (tok: string) => http().put('/devices/push-token').set(bearer(tok)).send({ token: 'fcm-shared', platform: 'android' });
      expect((await put(t.accessToken)).status).toBe(204);
      const ownerDev = (await tdb.owner.query("select id from staff_devices where push_token = 'fcm-shared'")).rows[0].id;
      // Same-user re-register is idempotent: same row.
      expect((await put(t.accessToken)).status).toBe(204);
      expect((await tdb.owner.query("select id from staff_devices where push_token = 'fcm-shared'")).rows).toEqual([{ id: ownerDev }]);

      const n = await rawStaff(t.tenantId);
      const delivery = randomUUID();
      await tdb.owner.query(
        "insert into notification_deliveries(id, tenant_id, notification_id, target, device_id, next_attempt_at) values ($1, $2, $3, 'staff_device', $4, now() - interval '1 second')",
        [delivery, t.tenantId, n, ownerDev],
      );

      expect((await put(asst)).status).toBe(204);
      const rows = (await tdb.owner.query("select id, user_id from staff_devices where push_token = 'fcm-shared'")).rows;
      expect(rows).toEqual([{ id: expect.any(String), user_id: await userIdOf('asst@mail.com') }]);
      expect(rows[0].id).not.toBe(ownerDev);

      const fake = app.get<FakePushSender>(PUSH_SENDER);
      fake.reset();
      const r = await app.get(PushWorker).runOnce(new Date());
      expect(r).toMatchObject({ claimed: 1, skipped: 1, sent: 0 });
      expect(fake.countFor('fcm-shared')).toBe(0);
      expect((await tdb.owner.query('select status from notification_deliveries where id = $1', [delivery])).rows[0].status).toBe('skipped');
    });

    it('the 31st staff write in a minute → 429 rate_limited', async () => {
      const t = await signupTeacher(app, 'owner@mail.com');
      for (let i = 0; i < 30; i++) {
        expect((await http().put('/devices/push-token').set(bearer(t.accessToken)).send({ token: `t${i}`, platform: 'android' })).status).toBe(204);
      }
      const r = await http().post('/alerts/seen').set(bearer(t.accessToken)).send({ upTo: randomUUID() });
      expect([r.status, r.body.error?.code]).toEqual([429, 'rate_limited']);
    });

    it('logout with pushToken deletes that device row; without it, logout behaves as before', async () => {
      await signupTeacher(app, 'owner@mail.com');
      const login = async () => (await http().post('/auth/login').send({ email: 'owner@mail.com', password: 'secret123' })).body;
      const s1 = await login();
      await http().put('/devices/push-token').set(bearer(s1.accessToken)).send({ token: 'fcm-a', platform: 'android' });
      await http().put('/devices/push-token').set(bearer(s1.accessToken)).send({ token: 'fcm-b', platform: 'android' });
      expect((await http().post('/auth/logout').send({ refreshToken: s1.refreshToken, pushToken: 'fcm-a' })).status).toBe(204);
      expect((await staffDevices()).map((d) => d.push_token)).toEqual(['fcm-b']);
      expect((await http().post('/auth/refresh').send({ refreshToken: s1.refreshToken })).status).toBe(401);

      const s2 = await login();
      expect((await http().post('/auth/logout').send({ refreshToken: s2.refreshToken })).status).toBe(204);
      expect((await staffDevices()).map((d) => d.push_token)).toEqual(['fcm-b']);
      expect((await http().post('/auth/refresh').send({ refreshToken: s2.refreshToken })).status).toBe(401);
      for (const pushToken of ['', 5, 'x'.repeat(4097)]) {
        expect((await http().post('/auth/logout').send({ refreshToken: s2.refreshToken, pushToken })).status).toBe(400);
      }
    });

    it("staff disable deletes the user's device rows; change-password deletes the caller's rows", async () => {
      const t = await signupTeacher(app, 'owner@mail.com');
      const asst = await staffSession(app, t.accessToken, { email: 'asst@mail.com', role: 'assistant' });
      const asstId = await userIdOf('asst@mail.com');
      await http().put('/devices/push-token').set(bearer(asst)).send({ token: 'fcm-asst', platform: 'android' });
      await http().put('/devices/push-token').set(bearer(t.accessToken)).send({ token: 'fcm-owner', platform: 'android' });
      expect((await http().patch(`/staff/${asstId}`).set(bearer(t.accessToken)).send({ status: 'disabled' })).status).toBe(200);
      expect((await staffDevices()).map((d) => d.push_token)).toEqual(['fcm-owner']);

      const s = (await http().post('/auth/login').send({ email: 'owner@mail.com', password: 'secret123' })).body;
      const c = await http()
        .post('/auth/change-password')
        .set(bearer(s.accessToken))
        .send({ currentPassword: 'secret123', newPassword: 'newsecret123', refreshToken: s.refreshToken });
      expect(c.status).toBe(204);
      expect(await staffDevices()).toEqual([]);
    });
  });
});
