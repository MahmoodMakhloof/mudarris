import { randomBytes, randomUUID } from 'node:crypto';
import type { PoolClient } from 'pg';
import { createTestDb, TestDb } from '../support/db';

/** Phase 2d Task 2: notification outbox schema, RLS, CHECKs and the claim/prune/quiet-hours functions. */
describe('notifications schema (0028)', () => {
  let db: TestDb;

  beforeAll(async () => {
    db = await createTestDb();
  }, 120_000);
  afterAll(async () => {
    await db?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await db.truncate();
  });

  const tenant = async (name = 'T'): Promise<string> => {
    const t = randomUUID();
    await db.owner.query('insert into tenants(id, display_name) values ($1, $2)', [t, name]);
    return t;
  };
  const student = async (t: string): Promise<string> => {
    const s = randomUUID();
    await db.owner.query("insert into students(id, tenant_id, name, card_code) values ($1, $2, 's', $3)", [s, t, `c-${s.slice(0, 8)}`]);
    return s;
  };
  /** A family device on an active code of `scope`; returns { device, code }. */
  const familyDevice = async (t: string, s: string, token: string | null, scope: 'parent' | 'student' = 'parent') => {
    const [code, device] = [randomUUID(), randomUUID()];
    await db.owner.query(
      'insert into access_codes(id, tenant_id, student_id, scope, code_hmac, code_enc) values ($1, $2, $3, $4, $5, $6)',
      [code, t, s, scope, randomBytes(32), randomBytes(16)],
    );
    await db.owner.query('insert into family_devices(id, tenant_id, access_code_id, token_hash, push_token) values ($1, $2, $3, $4, $5)', [
      device,
      t,
      code,
      randomBytes(32),
      token,
    ]);
    return { device, code };
  };
  const staffDevice = async (t: string, token: string, status: 'active' | 'disabled' = 'active') => {
    const [u, d] = [randomUUID(), randomUUID()];
    await db.owner.query("insert into staff_users(id, email, password_hash, display_name) values ($1, $2, 'h', 'U')", [u, `${u}@x.com`]);
    await db.owner.query("insert into memberships(id, tenant_id, user_id, role, status) values ($1, $2, $3, 'owner', $4)", [randomUUID(), t, u, status]);
    await db.owner.query('insert into staff_devices(id, tenant_id, user_id, push_token) values ($1, $2, $3, $4)', [d, t, u, token]);
    return { user: u, device: d };
  };
  const familyNotification = async (t: string, s: string, opts: { kind?: string; audience?: string; money?: boolean } = {}) => {
    const n = randomUUID();
    await db.owner.query(
      `insert into notifications(id, tenant_id, recipient, student_id, audience, kind, title, body, contains_money, dedupe_key)
       values ($1, $2, 'family', $3, $4, $5, 'title', 'body', $6, $7)`,
      [n, t, s, opts.audience ?? 'both', opts.kind ?? 'attendance_present', opts.money ?? false, `k|${n}`],
    );
    return n;
  };
  const delivery = async (t: string, n: string, target: 'family_device' | 'staff_device', device: string, nextAttemptAt = '2026-11-30T10:00:00Z') => {
    const id = randomUUID();
    await db.owner.query(
      'insert into notification_deliveries(id, tenant_id, notification_id, target, device_id, next_attempt_at) values ($1, $2, $3, $4, $5, $6)',
      [id, t, n, target, device, nextAttemptAt],
    );
    return id;
  };
  const asApp = async <T>(tenantId: string | null, fn: (c: PoolClient) => Promise<T>): Promise<T> => {
    const c = await db.app.connect();
    try {
      await c.query('begin');
      if (tenantId) await c.query("select set_config('app.tenant_id', $1, true)", [tenantId]);
      const out = await fn(c);
      await c.query('commit');
      return out;
    } catch (err) {
      await c.query('rollback');
      throw err;
    } finally {
      c.release();
    }
  };

  describe('RLS', () => {
    it('tenant A cannot see tenant B notifications or deliveries; no tenant context sees nothing', async () => {
      const [a, b] = [await tenant('A'), await tenant('B')];
      const [sa, sb] = [await student(a), await student(b)];
      const [na, nb] = [await familyNotification(a, sa), await familyNotification(b, sb)];
      await delivery(a, na, 'family_device', randomUUID());
      await delivery(b, nb, 'family_device', randomUUID());
      const seen = await asApp(a, async (c) => ({
        n: (await c.query('select id from notifications')).rows.map((r) => r.id),
        d: (await c.query('select notification_id from notification_deliveries')).rows.map((r) => r.notification_id),
      }));
      expect(seen).toEqual({ n: [na], d: [na] });
      expect((await db.app.query('select * from notifications')).rows).toHaveLength(0);
      expect((await db.app.query('select * from notification_deliveries')).rows).toHaveLength(0);
      expect((await db.app.query('select * from staff_devices')).rows).toHaveLength(0);
    });

    it('staff_devices (app role): a tenant B device is invisible to tenant A and cannot be updated or deleted', async () => {
      const [a, b] = [await tenant('A'), await tenant('B')];
      const da = await staffDevice(a, 'tok-a');
      const db_ = await staffDevice(b, 'tok-b');
      const r = await asApp(a, async (c) => ({
        seen: (await c.query('select id from staff_devices')).rows.map((x) => x.id),
        updated: (await c.query("update staff_devices set device_name = 'x' where id = $1", [db_.device])).rowCount,
        deleted: (await c.query('delete from staff_devices where id = $1', [db_.device])).rowCount,
      }));
      expect(r).toEqual({ seen: [da.device], updated: 0, deleted: 0 });
      expect((await db.owner.query('select device_name from staff_devices where id = $1', [db_.device])).rows).toEqual([{ device_name: null }]);
      await expect(
        asApp(a, (c) => c.query('insert into staff_devices(id, tenant_id, user_id, push_token) values ($1, $2, $3, $4)', [randomUUID(), b, db_.user, 'tok-x'])),
      ).rejects.toMatchObject({ code: '42501' });
    });

    it('a family notification pointing at another tenant student fails the composite FK (23503)', async () => {
      const [a, b] = [await tenant('A'), await tenant('B')];
      const sb = await student(b);
      await expect(familyNotification(a, sb)).rejects.toMatchObject({ code: '23503' });
    });

    it('a staff device for a user who is a member of another tenant fails the composite FK (23503)', async () => {
      const [a, b] = [await tenant('A'), await tenant('B')];
      const { user } = await staffDevice(b, 'tok-b');
      await expect(
        db.owner.query('insert into staff_devices(id, tenant_id, user_id, push_token) values ($1, $2, $3, $4)', [randomUUID(), a, user, 'tok-a']),
      ).rejects.toMatchObject({ code: '23503' });
    });

    it('the owner policies exist for the definer functions (FORCE RLS binds a non-superuser owner)', async () => {
      const { rows } = await db.owner.query(
        `select tablename, cmd from pg_policies
         where schemaname = 'public' and policyname like 'notify_owner_%'
         order by tablename, cmd`,
      );
      expect(rows).toEqual([
        { tablename: 'family_devices', cmd: 'UPDATE' },
        { tablename: 'notification_deliveries', cmd: 'SELECT' },
        { tablename: 'notification_deliveries', cmd: 'UPDATE' },
        { tablename: 'notifications', cmd: 'SELECT' },
        { tablename: 'staff_devices', cmd: 'DELETE' },
        { tablename: 'staff_devices', cmd: 'SELECT' },
      ]);
    });
  });

  describe('CHECK constraints (23514)', () => {
    let t: string;
    let s: string;
    beforeEach(async () => {
      t = await tenant();
      s = await student(t);
    });

    it('payment_recorded with audience both is refused', async () => {
      await expect(familyNotification(t, s, { kind: 'payment_recorded', audience: 'both' })).rejects.toMatchObject({ code: '23514' });
      await expect(familyNotification(t, s, { kind: 'payment_recorded', audience: 'parent', money: true })).resolves.toBeDefined();
    });

    it('contains_money with audience student is refused', async () => {
      await expect(familyNotification(t, s, { kind: 'daily_summary', audience: 'student', money: true })).rejects.toMatchObject({ code: '23514' });
    });

    it('a family row without student_id is refused; a staff row with a student is refused', async () => {
      await expect(
        db.owner.query(
          "insert into notifications(id, tenant_id, recipient, audience, kind, title, body, dedupe_key) values ($1, $2, 'family', 'both', 'homework', 't', 'b', 'k1')",
          [randomUUID(), t],
        ),
      ).rejects.toMatchObject({ code: '23514' });
      await expect(
        db.owner.query(
          "insert into notifications(id, tenant_id, recipient, student_id, audience, kind, title, body, dedupe_key) values ($1, $2, 'staff', $3, 'both', 'pending_registration', 't', 'b', 'k2')",
          [randomUUID(), t, s],
        ),
      ).rejects.toMatchObject({ code: '23514' });
    });

    it('a family row with a permission, an empty title and a non-object data are refused', async () => {
      const ins = (cols: string, vals: string) =>
        db.owner.query(
          `insert into notifications(id, tenant_id, recipient, student_id, audience, kind, dedupe_key, ${cols}) values ($1, $2, 'family', $3, 'both', 'homework', $4, ${vals})`,
          [randomUUID(), t, s, randomUUID()],
        );
      await expect(ins('title, body, permission', "'t', 'b', 'view_students'")).rejects.toMatchObject({ code: '23514' });
      await expect(ins('title, body', "'', 'b'")).rejects.toMatchObject({ code: '23514' });
      await expect(ins('title, body, data', "'t', 'b', '[]'")).rejects.toMatchObject({ code: '23514' });
    });

    it('dedupe_key is unique per tenant', async () => {
      const ins = () =>
        db.owner.query(
          "insert into notifications(id, tenant_id, recipient, permission, kind, title, body, dedupe_key) values ($1, $2, 'staff', 'view_students', 'pending_registration', 't', 'b', 'same')",
          [randomUUID(), t],
        );
      await ins();
      await expect(ins()).rejects.toMatchObject({ code: '23505' });
    });

    it('quiet hours: start without end, and start = end, are refused', async () => {
      await asApp(t, (c) => c.query("insert into teacher_profiles(tenant_id, display_name) values ($1, 'T')", [t]));
      const set = (start: number | null, end: number | null) =>
        asApp(t, (c) => c.query('update teacher_profiles set quiet_hours_start = $1, quiet_hours_end = $2', [start, end]));
      await expect(set(22, null)).rejects.toMatchObject({ code: '23514' });
      await expect(set(null, 7)).rejects.toMatchObject({ code: '23514' });
      await expect(set(7, 7)).rejects.toMatchObject({ code: '23514' });
      await expect(set(24, 7)).rejects.toMatchObject({ code: '23514' });
      await expect(set(22, 7)).resolves.toBeDefined();
      const { rows } = await db.owner.query('select daily_summary_enabled, daily_summary_hour, quiet_hours_start, quiet_hours_end from teacher_profiles');
      expect(rows).toEqual([{ daily_summary_enabled: true, daily_summary_hour: 21, quiet_hours_start: 22, quiet_hours_end: 7 }]);
    });

    it('family_devices gets push columns with defaults; memberships gets alerts_seen_at', async () => {
      const { device } = await familyDevice(t, s, null);
      expect((await db.owner.query('select push_token, push_token_updated_at, muted_kinds, notifications_seen_at from family_devices where id = $1', [device])).rows).toEqual([
        { push_token: null, push_token_updated_at: null, muted_kinds: [], notifications_seen_at: null },
      ]);
      await expect(db.owner.query("update family_devices set push_token = '' where id = $1", [device])).rejects.toMatchObject({ code: '23514' });
      await expect(db.owner.query('select alerts_seen_at from memberships limit 0')).resolves.toBeDefined();
    });
  });

  it('mudarris_app cannot UPDATE or DELETE notifications (42501)', async () => {
    const t = await tenant();
    const s = await student(t);
    await familyNotification(t, s);
    await expect(asApp(t, (c) => c.query("update notifications set title = 'x'"))).rejects.toMatchObject({ code: '42501' });
    await expect(asApp(t, (c) => c.query('delete from notifications'))).rejects.toMatchObject({ code: '42501' });
  });

  describe('claim_notification_deliveries', () => {
    const NOW = '2026-11-30T12:00:00.000Z';
    const claim = (now: string, claimId: string, limit = 50) =>
      db.app.query('select * from claim_notification_deliveries($1, $2, 120, $3) order by delivery_id', [now, limit, claimId]).then((r) => r.rows);

    it('claims due rows across tenants outside any tenant context, leases them, and re-offers them after the lease', async () => {
      const [a, b] = [await tenant('A'), await tenant('B')];
      const sa = await student(a);
      const fa = await familyDevice(a, sa, 'tok-a');
      const fb = await staffDevice(b, 'tok-b');
      const na = await familyNotification(a, sa, { kind: 'homework' });
      const nb = randomUUID();
      await db.owner.query(
        "insert into notifications(id, tenant_id, recipient, permission, kind, title, body, dedupe_key) values ($1, $2, 'staff', 'view_students', 'pending_registration', 'st', 'sb', 'k')",
        [nb, b],
      );
      const da = await delivery(a, na, 'family_device', fa.device);
      const db_ = await delivery(b, nb, 'staff_device', fb.device);
      await delivery(a, na, 'family_device', randomUUID(), '2026-11-30T13:00:00Z'); // not yet due
      const c1 = randomUUID();

      const first = await claim(NOW, c1);
      expect(first).toHaveLength(2);
      const byId = Object.fromEntries(first.map((r) => [r.delivery_id, r]));
      expect(byId[da]).toMatchObject({
        tenant_id: a,
        notification_id: na,
        kind: 'homework',
        title: 'title',
        body: 'body',
        data: {},
        student_id: sa,
        audience: 'both',
        target: 'family_device',
        device_id: fa.device,
        push_token: 'tok-a',
        attempts: 1,
      });
      expect(byId[da].notification_created_at).toBeInstanceOf(Date);
      expect(byId[db_]).toMatchObject({ tenant_id: b, notification_id: nb, kind: 'pending_registration', student_id: null, audience: null, target: 'staff_device', push_token: 'tok-b', attempts: 1 });
      const leased = await db.owner.query('select claim_id, claimed_until from notification_deliveries where id = any($1) order by id', [[da, db_]]);
      for (const r of leased.rows) expect(r).toEqual({ claim_id: c1, claimed_until: new Date('2026-11-30T12:02:00.000Z') });

      // Within the lease: nothing.
      expect(await claim('2026-11-30T12:01:59Z', randomUUID())).toEqual([]);
      // After the lease: both again, attempts 2, new claim id.
      const c2 = randomUUID();
      const again = await claim('2026-11-30T12:02:01Z', c2);
      expect(again.map((r) => [r.delivery_id, r.attempts]).sort()).toEqual([[da, 2], [db_, 2]].sort());
      expect((await db.owner.query('select distinct claim_id from notification_deliveries where id = any($1)', [[da, db_]])).rows).toEqual([{ claim_id: c2 }]);
    });

    it('honours the limit (capped at 200), ordering by next_attempt_at, and skips non-pending rows', async () => {
      const t = await tenant();
      const s = await student(t);
      const n = await familyNotification(t, s);
      const early = await delivery(t, n, 'family_device', randomUUID(), '2026-11-30T09:00:00Z');
      await delivery(t, n, 'family_device', randomUUID(), '2026-11-30T10:00:00Z');
      const sent = await delivery(t, n, 'family_device', randomUUID(), '2026-11-30T08:00:00Z');
      await db.owner.query("update notification_deliveries set status = 'sent' where id = $1", [sent]);
      const got = await claim(NOW, randomUUID(), 1);
      expect(got.map((r) => r.delivery_id)).toEqual([early]);
    });

    it('resolves the push token at claim time: revoked device, inactive code, disabled membership or a missing device → NULL', async () => {
      const t = await tenant();
      const s = await student(t);
      const revoked = await familyDevice(t, s, 'tok-revoked');
      await db.owner.query('update family_devices set revoked_at = now() where id = $1', [revoked.device]);
      const rotated = await familyDevice(t, s, 'tok-rotated', 'student');
      await db.owner.query('update access_codes set active = false where id = $1', [rotated.code]);
      const disabled = await staffDevice(t, 'tok-disabled', 'disabled');
      const live = await familyDevice(t, await student(t), 'tok-live');
      const n = await familyNotification(t, s);
      const ids = {
        revoked: await delivery(t, n, 'family_device', revoked.device),
        rotated: await delivery(t, n, 'family_device', rotated.device),
        disabled: await delivery(t, n, 'staff_device', disabled.device),
        missing: await delivery(t, n, 'staff_device', randomUUID()),
        // A family delivery pointing at a staff device id must not resolve the staff token.
        crossed: await delivery(t, n, 'family_device', (await staffDevice(t, 'tok-staff')).device),
        live: await delivery(t, n, 'family_device', live.device),
      };
      const rows = await claim(NOW, randomUUID());
      const tok = Object.fromEntries(rows.map((r) => [r.delivery_id, r.push_token]));
      expect(tok).toEqual({
        [ids.revoked]: null,
        [ids.rotated]: null,
        [ids.disabled]: null,
        [ids.missing]: null,
        [ids.crossed]: null,
        [ids.live]: 'tok-live',
      });
    });

    it('two concurrent claims never return the same row', async () => {
      const t = await tenant();
      const s = await student(t);
      const n = await familyNotification(t, s);
      for (let i = 0; i < 30; i++) await delivery(t, n, 'family_device', randomUUID());
      const [x, y] = await Promise.all([claim(NOW, randomUUID(), 20), claim(NOW, randomUUID(), 20)]);
      const ids = [...x, ...y].map((r) => r.delivery_id);
      expect(new Set(ids).size).toBe(ids.length);
      expect(ids.length).toBe(30);
    });
  });

  describe('prune_push_token', () => {
    it('clears the token on family devices and deletes staff devices holding it, in every tenant', async () => {
      const [a, b] = [await tenant('A'), await tenant('B')];
      const sa = await student(a);
      const fa = await familyDevice(a, sa, 'dead-token');
      const other = await familyDevice(a, sa, 'other-token', 'student');
      const sb = await staffDevice(b, 'dead-token');
      const keep = await staffDevice(b, 'keep-token');
      const { rows } = await db.app.query('select prune_push_token($1) as n', ['dead-token']);
      expect(rows).toEqual([{ n: 2 }]);
      expect((await db.owner.query('select id, push_token from family_devices order by push_token nulls first')).rows).toEqual([
        { id: fa.device, push_token: null },
        { id: other.device, push_token: 'other-token' },
      ]);
      expect((await db.owner.query('select id from staff_devices')).rows).toEqual([{ id: keep.device }]);
      expect(sb.device).not.toBe(keep.device);
      expect((await db.app.query('select prune_push_token($1) as n', ['dead-token'])).rows).toEqual([{ n: 0 }]);
    });
  });

  describe('quiet_hours_release', () => {
    const release = async (now: string, tz: string, start: number, end: number): Promise<string> => {
      const { rows } = await db.app.query('select quiet_hours_release($1, $2, $3, $4) as at', [now, tz, start, end]);
      return (rows[0].at as Date).toISOString();
    };

    it('Cairo 22→7: inside the window releases at the next local 07:00, DST-correct; outside is unchanged', async () => {
      expect(await release('2026-11-30T20:30:00Z', 'Africa/Cairo', 22, 7)).toBe('2026-12-01T05:00:00.000Z');
      expect(await release('2026-07-15T21:00:00Z', 'Africa/Cairo', 22, 7)).toBe('2026-07-16T04:00:00.000Z');
      expect(await release('2026-11-30T10:00:00Z', 'Africa/Cairo', 22, 7)).toBe('2026-11-30T10:00:00.000Z');
      // The window end itself is outside.
      expect(await release('2026-11-30T05:00:00Z', 'Africa/Cairo', 22, 7)).toBe('2026-11-30T05:00:00.000Z');
    });

    it('a non-wrapping window 13→15 at 14:00 local releases at 15:00 local the same day', async () => {
      expect(await release('2026-11-30T12:00:00Z', 'Africa/Cairo', 13, 15)).toBe('2026-11-30T13:00:00.000Z');
      expect(await release('2026-11-30T15:00:00Z', 'Africa/Cairo', 13, 15)).toBe('2026-11-30T15:00:00.000Z');
    });

    it('no window (nulls) returns now', async () => {
      const { rows } = await db.app.query("select quiet_hours_release('2026-11-30T20:30:00Z', 'Africa/Cairo', null, null) as at");
      expect((rows[0].at as Date).toISOString()).toBe('2026-11-30T20:30:00.000Z');
    });
  });
});
