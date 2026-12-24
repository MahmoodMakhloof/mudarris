import { randomBytes, randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import type { Rendered } from '../../src/notifications/copy';
import { type FamilyEnqueue, NotificationService, type StaffEnqueue } from '../../src/notifications/notification.service';
import { SyncWriter } from '../../src/sync/sync-writer';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

/** Phase 2d Task 4: transactional enqueue (outbox + per-device fan-out), mutes, quiet hours, profile fields. */
describe('NotificationService.enqueue', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let svc: NotificationService;
  let writer: SyncWriter;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
    redis = new Redis(loadEnv().REDIS_URL);
    svc = app.get(NotificationService);
    writer = app.get(SyncWriter);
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

  const NOW = new Date('2026-11-30T10:00:00Z');
  const plain: Rendered = { title: 'تسجيل حضور', body: 'تم تسجيل الحضور', containsMoney: false };
  const money: Rendered = { title: 'دفعة', body: 'تم دفع 250.00 ج.م', containsMoney: true };

  /** enqueue inside SyncWriter.run, as hooks do (caller's tenant transaction). */
  const enqueue = (tenantId: string, n: FamilyEnqueue | StaffEnqueue, now = NOW) =>
    writer.run(tenantId, (trx) => svc.enqueue(trx, tenantId, n, now)).then((r) => r.result);

  const student = async (t: string): Promise<string> => {
    const s = randomUUID();
    await tdb.owner.query("insert into students(id, tenant_id, name, card_code) values ($1, $2, 'Ali', $3)", [s, t, `c-${s.slice(0, 8)}`]);
    return s;
  };
  const code = async (t: string, s: string, scope: 'parent' | 'student', active = true): Promise<string> => {
    const c = randomUUID();
    await tdb.owner.query(
      'insert into access_codes(id, tenant_id, student_id, scope, code_hmac, code_enc, active) values ($1, $2, $3, $4, $5, $6, $7)',
      [c, t, s, scope, randomBytes(32), randomBytes(16), active],
    );
    return c;
  };
  const familyDevice = async (t: string, codeId: string, token: string | null, opts: { muted?: string[]; revoked?: boolean } = {}) => {
    const d = randomUUID();
    await tdb.owner.query(
      'insert into family_devices(id, tenant_id, access_code_id, token_hash, push_token, muted_kinds, revoked_at) values ($1, $2, $3, $4, $5, $6, $7)',
      [d, t, codeId, randomBytes(32), token, opts.muted ?? [], opts.revoked ? NOW : null],
    );
    return d;
  };
  const staffDevice = async (t: string, userId: string, token: string): Promise<string> => {
    const d = randomUUID();
    await tdb.owner.query('insert into staff_devices(id, tenant_id, user_id, push_token) values ($1, $2, $3, $4)', [d, t, userId, token]);
    return d;
  };
  const userIdOf = async (email: string): Promise<string> =>
    (await tdb.owner.query('select id from staff_users where email = $1', [email])).rows[0].id;
  const deliveries = async (t: string) =>
    (
      await tdb.owner.query(
        'select notification_id, target, device_id, status, next_attempt_at, can_wait from notification_deliveries where tenant_id = $1 order by device_id',
        [t],
      )
    ).rows;
  const counts = async (t: string) => ({
    n: Number((await tdb.owner.query('select count(*) from notifications where tenant_id = $1', [t])).rows[0].count),
    d: Number((await tdb.owner.query('select count(*) from notification_deliveries where tenant_id = $1', [t])).rows[0].count),
  });

  /** A student with parent device P (token), student device S (token), parent device Q (no token). */
  async function family() {
    const a = await signupTeacher(app, 'owner@mail.com');
    const s = await student(a.tenantId);
    const [pc, sc] = [await code(a.tenantId, s, 'parent'), await code(a.tenantId, s, 'student')];
    const P = await familyDevice(a.tenantId, pc, 'tok-p');
    const S = await familyDevice(a.tenantId, sc, 'tok-s');
    const Q = await familyDevice(a.tenantId, pc, null);
    return { a, t: a.tenantId, s, pc, sc, P, S, Q };
  }
  const fam = (s: string, over: Partial<FamilyEnqueue> = {}): FamilyEnqueue => ({
    recipient: 'family',
    kind: 'attendance_present',
    studentId: s,
    audience: 'both',
    rendered: plain,
    data: { studentId: s },
    dedupeKey: `attendance|${randomUUID()}|present`,
    ...over,
  });

  it('only what is told to everybody at one hour can wait: the summary and the fees, not «he arrived»', async () => {
    const f = await family();
    const waits = async (kind: FamilyEnqueue['kind']) => {
      const r = await enqueue(f.t, fam(f.s, { kind, audience: 'parent', dedupeKey: `k|${kind}` }));
      return (await deliveries(f.t)).find((d) => d.notification_id === r!.id)!.can_wait;
    };
    expect(await waits('attendance_present')).toBe(false);
    expect(await waits('class_change')).toBe(false);
    expect(await waits('daily_summary')).toBe(true);
    expect(await waits('fees_due')).toBe(true);
  });

  it('family "both": one pending delivery per tokened device (P, S), none for Q; the row carries the rendered copy', async () => {
    const f = await family();
    const r = await enqueue(f.t, fam(f.s, { dedupeKey: 'attendance|x|present' }));
    expect(r).toEqual({ id: expect.any(String), deliveries: 2 });
    const ds = await deliveries(f.t);
    expect(ds.map((d) => d.device_id).sort()).toEqual([f.P, f.S].sort());
    for (const d of ds) {
      expect(d).toMatchObject({ notification_id: r!.id, target: 'family_device', status: 'pending' });
      expect(d.next_attempt_at.toISOString()).toBe(NOW.toISOString());
    }
    const { rows } = await tdb.owner.query('select * from notifications where id = $1', [r!.id]);
    expect(rows[0]).toMatchObject({
      tenant_id: f.t,
      recipient: 'family',
      student_id: f.s,
      audience: 'both',
      permission: null,
      kind: 'attendance_present',
      title: plain.title,
      body: plain.body,
      data: { studentId: f.s },
      contains_money: false,
      dedupe_key: 'attendance|x|present',
    });
    expect(rows[0].created_at.toISOString()).toBe(NOW.toISOString());
  });

  it('audience "parent" (money): only the parent device P', async () => {
    const f = await family();
    const r = await enqueue(f.t, fam(f.s, { kind: 'payment_recorded', audience: 'parent', rendered: money, dedupeKey: 'payment|e1' }));
    expect(r?.deliveries).toBe(1);
    expect((await deliveries(f.t)).map((d) => d.device_id)).toEqual([f.P]);
    expect((await tdb.owner.query('select contains_money from notifications')).rows[0].contains_money).toBe(true);
  });

  it('audience "student": only the student device S', async () => {
    const f = await family();
    await enqueue(f.t, fam(f.s, { audience: 'student' }));
    expect((await deliveries(f.t)).map((d) => d.device_id)).toEqual([f.S]);
  });

  it('a device that muted the kind gets no delivery, but the in-app notification row exists', async () => {
    const f = await family();
    await tdb.owner.query("update family_devices set muted_kinds = '{homework}' where id = $1", [f.P]);
    const r = await enqueue(f.t, fam(f.s, { kind: 'homework', dedupeKey: 'homework|h1|done' }));
    expect(r?.deliveries).toBe(1);
    expect((await deliveries(f.t)).map((d) => d.device_id)).toEqual([f.S]);
    expect((await counts(f.t)).n).toBe(1);
    // Another kind still reaches P.
    await enqueue(f.t, fam(f.s, { kind: 'attendance_absent' }));
    expect((await deliveries(f.t)).filter((d) => d.device_id === f.P)).toHaveLength(1);
  });

  it('a revoked device and a device on a rotated (inactive) code get no delivery', async () => {
    const f = await family();
    await familyDevice(f.t, f.pc, 'tok-revoked', { revoked: true });
    const old = await code(f.t, f.s, 'parent', false);
    await familyDevice(f.t, old, 'tok-old-code');
    const r = await enqueue(f.t, fam(f.s));
    expect(r?.deliveries).toBe(2);
    expect((await deliveries(f.t)).map((d) => d.device_id).sort()).toEqual([f.P, f.S].sort());
  });

  it('only devices of this student are targeted', async () => {
    const f = await family();
    const other = await student(f.t);
    await familyDevice(f.t, await code(f.t, other, 'parent'), 'tok-other');
    const r = await enqueue(f.t, fam(f.s));
    expect(r?.deliveries).toBe(2);
  });

  it('the same dedupeKey twice: the second returns null and writes nothing', async () => {
    const f = await family();
    expect(await enqueue(f.t, fam(f.s, { dedupeKey: 'attendance|dup|present' }))).not.toBeNull();
    const before = await counts(f.t);
    expect(before).toEqual({ n: 1, d: 2 });
    await familyDevice(f.t, f.pc, 'tok-new'); // a new device must not get a delivery for the duplicate
    expect(await enqueue(f.t, fam(f.s, { dedupeKey: 'attendance|dup|present', rendered: { ...plain, body: 'other' } }))).toBeNull();
    expect(await counts(f.t)).toEqual(before);
  });

  it('containsMoney with audience "both" (or "student", or staff) throws a programming error and writes nothing', async () => {
    const f = await family();
    await expect(enqueue(f.t, fam(f.s, { rendered: money, audience: 'both' }))).rejects.toThrow(/money/i);
    await expect(enqueue(f.t, fam(f.s, { rendered: money, audience: 'student' }))).rejects.toThrow(/money/i);
    await expect(
      enqueue(f.t, { recipient: 'staff', kind: 'pending_registration', rendered: money, dedupeKey: 'pending_registration|r0' }),
    ).rejects.toThrow(/money/i);
    expect(await counts(f.t)).toEqual({ n: 0, d: 0 });
  });

  it('enqueue rolls back with the caller transaction', async () => {
    const f = await family();
    await expect(
      writer.run(f.t, async (trx) => {
        await svc.enqueue(trx, f.t, fam(f.s), NOW);
        throw new Error('caller failed');
      }),
    ).rejects.toThrow('caller failed');
    expect(await counts(f.t)).toEqual({ n: 0, d: 0 });
  });

  it('cross-tenant: enqueue under tenant A for tenant B (42501) or for a tenant B student (23503) writes nothing', async () => {
    const [f, g] = [await family(), await (async () => { const b = await signupTeacher(app, 'b@mail.com'); return { t: b.tenantId, s: await student(b.tenantId) }; })()];
    await expect(writer.run(f.t, (trx) => svc.enqueue(trx, g.t, fam(g.s), NOW))).rejects.toMatchObject({ code: '42501' });
    await expect(enqueue(f.t, fam(g.s))).rejects.toMatchObject({ code: '23503' });
    expect([await counts(f.t), await counts(g.t)]).toEqual([{ n: 0, d: 0 }, { n: 0, d: 0 }]);
  });

  it('staff fan-out: owner and permitted active staff only', async () => {
    const a = await signupTeacher(app, 'owner@mail.com');
    const t = a.tenantId;
    await staffSession(app, a.accessToken, { email: 'asst@mail.com', role: 'assistant' });
    await staffSession(app, a.accessToken, { email: 'cash@mail.com', role: 'cashier', permissions: ['collect_payments', 'view_payments'] });
    await staffSession(app, a.accessToken, { email: 'off@mail.com', role: 'assistant' });
    const [asst, cash, off] = [await userIdOf('asst@mail.com'), await userIdOf('cash@mail.com'), await userIdOf('off@mail.com')];
    await tdb.owner.query("update memberships set status = 'disabled' where user_id = $1", [off]);
    const dOwner = await staffDevice(t, a.userId, 'tok-owner');
    const dAsst = await staffDevice(t, asst, 'tok-asst');
    await staffDevice(t, cash, 'tok-cash');
    await staffDevice(t, off, 'tok-off');

    const r = await enqueue(t, { recipient: 'staff', kind: 'pending_registration', rendered: plain, data: { registrationId: 'r1' }, dedupeKey: 'pending_registration|r1' });
    expect(r?.deliveries).toBe(2);
    const ds = await deliveries(t);
    expect(ds.map((d) => d.device_id).sort()).toEqual([dOwner, dAsst].sort());
    expect(ds.every((d) => d.target === 'staff_device' && d.status === 'pending')).toBe(true);
    const { rows } = await tdb.owner.query('select recipient, student_id, audience, permission from notifications');
    expect(rows).toEqual([{ recipient: 'staff', student_id: null, audience: null, permission: 'view_students' }]);
  });

  it('quiet hours 22->7 Cairo: a delivery at 22:30 local waits until 07:00 local; the in-app row is immediate', async () => {
    const f = await family();
    await tdb.owner.query('update teacher_profiles set quiet_hours_start = 22, quiet_hours_end = 7 where tenant_id = $1', [f.t]);
    const now = new Date('2026-11-30T20:30:00Z');
    const r = await enqueue(f.t, fam(f.s), now);
    const ds = await deliveries(f.t);
    expect(ds).toHaveLength(2);
    for (const d of ds) expect(d.next_attempt_at.toISOString()).toBe('2026-12-01T05:00:00.000Z');
    const n = await tdb.owner.query('select created_at from notifications where id = $1', [r!.id]);
    expect(n.rows[0].created_at.toISOString()).toBe(now.toISOString());
    // Outside the window: immediate.
    await enqueue(f.t, fam(f.s), new Date('2026-11-30T10:00:00Z'));
    const later = (await deliveries(f.t)).filter((d) => d.notification_id !== r!.id);
    for (const d of later) expect(d.next_attempt_at.toISOString()).toBe('2026-11-30T10:00:00.000Z');
  });

  it('voice() returns the teacher voice, timezone and quiet hours in one read', async () => {
    const f = await family();
    await tdb.owner.query(
      "update teacher_profiles set display_name = 'Sara', honorific = 'miss', gender = 'female', quiet_hours_start = 22, quiet_hours_end = 7 where tenant_id = $1",
      [f.t],
    );
    const v = await writer.run(f.t, (trx) => svc.voice(trx)).then((r) => r.result);
    expect(v).toEqual({ honorific: 'miss', gender: 'female', displayName: 'Sara', timezone: 'Africa/Cairo', quietStart: 22, quietEnd: 7 });
  });

  describe('profile.patch notification fields', () => {
    const http = () => request(app.getHttpServer());
    const patch = async (token: string, fields: object) => (await postCommands(app, token, [cmd('profile.patch', { fields })])).body.results[0];

    it('defaults are in GET /profile and the feed', async () => {
      const a = await signupTeacher(app, 'owner@mail.com');
      const p = await http().get('/profile').set({ Authorization: `Bearer ${a.accessToken}` });
      expect(p.body).toMatchObject({ dailySummaryEnabled: true, dailySummaryHour: 21, quietHoursStart: null, quietHoursEnd: null });
    });

    it('validates the quiet-hours pair on the merged row; summary fields patch; cashier is forbidden', async () => {
      const a = await signupTeacher(app, 'owner@mail.com');
      expect(await patch(a.accessToken, { quietHoursStart: 22 })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      expect(await patch(a.accessToken, { quietHoursStart: 22, quietHoursEnd: 22 })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      expect(await patch(a.accessToken, { quietHoursStart: 24, quietHoursEnd: 7 })).toMatchObject({ status: 'rejected', code: 'validation_failed' });

      expect(await patch(a.accessToken, { quietHoursStart: 22, quietHoursEnd: 7 })).toMatchObject({ status: 'applied' });
      const feed = await http().get('/sync/changes?after=0').set({ Authorization: `Bearer ${a.accessToken}` });
      const prof = feed.body.changes.filter((c: { entity: string }) => c.entity === 'teacher_profiles').pop();
      expect(prof.data).toMatchObject({ quietHoursStart: 22, quietHoursEnd: 7, dailySummaryEnabled: true, dailySummaryHour: 21 });

      expect(await patch(a.accessToken, { quietHoursStart: 23 })).toMatchObject({ status: 'applied' });
      expect(await patch(a.accessToken, { quietHoursEnd: 23 })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      expect(await patch(a.accessToken, { quietHoursStart: null })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      expect(await patch(a.accessToken, { dailySummaryEnabled: false, dailySummaryHour: 20 })).toMatchObject({ status: 'applied' });
      const p = await http().get('/profile').set({ Authorization: `Bearer ${a.accessToken}` });
      expect(p.body).toMatchObject({ quietHoursStart: 23, quietHoursEnd: 7, dailySummaryEnabled: false, dailySummaryHour: 20 });

      expect(await patch(a.accessToken, { quietHoursStart: null, quietHoursEnd: null })).toMatchObject({ status: 'applied' });
      expect((await http().get('/profile').set({ Authorization: `Bearer ${a.accessToken}` })).body).toMatchObject({
        quietHoursStart: null,
        quietHoursEnd: null,
      });
      expect(await patch(a.accessToken, { dailySummaryHour: 24 })).toMatchObject({ status: 'rejected', code: 'validation_failed' });

      const cashier = await staffSession(app, a.accessToken, { email: 'cash@mail.com', role: 'cashier' });
      expect(await patch(cashier, { quietHoursStart: 22, quietHoursEnd: 7 })).toMatchObject({ status: 'rejected', code: 'forbidden' });
    });
  });
});
