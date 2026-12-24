import { randomBytes, randomUUID } from 'node:crypto';
import { INestApplication, Logger } from '@nestjs/common';
import Redis from 'ioredis';
import { loadEnv } from '../../src/config/env';
import type { Env } from '../../src/config/env.module';
import { PUSH_SENDER } from '../../src/notifications/push/push-sender';
import { PushScheduler } from '../../src/notifications/push-scheduler';
import { PushWorker } from '../../src/notifications/push-worker';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { FakePushSender } from '../support/fakes';
import { signupTeacher } from '../support/sync';

/** Phase 2d Task 5: the fenced, leased push delivery worker (Review Focus 2) and its scheduler. */
describe('PushWorker', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let worker: PushWorker;
  let fake: FakePushSender;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
    redis = new Redis(loadEnv().REDIS_URL);
    worker = app.get(PushWorker);
    fake = app.get(PUSH_SENDER);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    fake.reset();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const NOW = new Date('2026-12-01T10:00:00Z');
  const at = (ms: number) => new Date(NOW.getTime() + ms);
  let emailN = 0;

  const tenant = () => signupTeacher(app, `owner${++emailN}-${randomBytes(3).toString('hex')}@mail.com`);
  const student = async (t: string): Promise<string> => {
    const s = randomUUID();
    await tdb.owner.query("insert into students(id, tenant_id, name, card_code) values ($1, $2, 'Ali', $3)", [s, t, `c-${s.slice(0, 8)}`]);
    return s;
  };
  const code = async (t: string, s: string, scope: 'parent' | 'student' = 'parent'): Promise<string> => {
    const c = randomUUID();
    await tdb.owner.query(
      'insert into access_codes(id, tenant_id, student_id, scope, code_hmac, code_enc, active) values ($1, $2, $3, $4, $5, $6, true)',
      [c, t, s, scope, randomBytes(32), randomBytes(16)],
    );
    return c;
  };
  const familyDevice = async (t: string, codeId: string, token: string | null): Promise<string> => {
    const d = randomUUID();
    await tdb.owner.query('insert into family_devices(id, tenant_id, access_code_id, token_hash, push_token) values ($1, $2, $3, $4, $5)', [
      d,
      t,
      codeId,
      randomBytes(32),
      token,
    ]);
    return d;
  };
  const staffDevice = async (t: string, userId: string, token: string): Promise<string> => {
    const d = randomUUID();
    await tdb.owner.query('insert into staff_devices(id, tenant_id, user_id, push_token) values ($1, $2, $3, $4)', [d, t, userId, token]);
    return d;
  };
  const notification = async (
    t: string,
    o: { studentId?: string; kind?: string; audience?: string; createdAt?: Date; staff?: boolean } = {},
  ): Promise<string> => {
    const n = randomUUID();
    const staff = o.staff ?? false;
    await tdb.owner.query(
      `insert into notifications(id, tenant_id, recipient, student_id, audience, permission, kind, title, body, dedupe_key, created_at)
       values ($1, $2, $3, $4, $5, $6, $7, 'عنوان', 'نص', $8, $9)`,
      [
        n,
        t,
        staff ? 'staff' : 'family',
        staff ? null : o.studentId,
        staff ? null : (o.audience ?? 'both'),
        staff ? 'students.view' : null,
        o.kind ?? (staff ? 'pending_registration' : 'attendance_present'),
        `k-${n}`,
        o.createdAt ?? NOW,
      ],
    );
    return n;
  };
  const delivery = async (t: string, n: string, deviceId: string, o: { staff?: boolean; nextAt?: Date; canWait?: boolean } = {}): Promise<string> => {
    const id = randomUUID();
    await tdb.owner.query(
      `insert into notification_deliveries(id, tenant_id, notification_id, target, device_id, next_attempt_at, can_wait)
       values ($1, $2, $3, $4, $5, $6, $7)`,
      [id, t, n, o.staff ? 'staff_device' : 'family_device', deviceId, o.nextAt ?? NOW, o.canWait ?? false],
    );
    return id;
  };
  const row = async (id: string) => (await tdb.owner.query('select * from notification_deliveries where id = $1', [id])).rows[0];

  /** One tenant, one student, one parent device with `token`, one due delivery. */
  async function one(token: string, o: { kind?: string; audience?: string; createdAt?: Date } = {}) {
    const a = await tenant();
    const s = await student(a.tenantId);
    const c = await code(a.tenantId, s);
    const d = await familyDevice(a.tenantId, c, token);
    const n = await notification(a.tenantId, { studentId: s, ...o });
    const id = await delivery(a.tenantId, n, d);
    return { a, t: a.tenantId, s, c, d, n, id };
  }

  /** One tenant, one notification, one parent device + due delivery per token. */
  async function many(tokens: string[]) {
    const a = await tenant();
    const s = await student(a.tenantId);
    const c = await code(a.tenantId, s);
    const n = await notification(a.tenantId, { studentId: s });
    const out: Array<{ token: string; d: string; id: string }> = [];
    for (const token of tokens) {
      const d = await familyDevice(a.tenantId, c, token);
      out.push({ token, d, id: await delivery(a.tenantId, n, d) });
    }
    return out;
  }

  it('sends with the payload contract: data strings, channel by kind, collapseKey = notificationId', async () => {
    const f = await one('tok-pay', { kind: 'payment_recorded', audience: 'parent' });
    const r = await worker.runOnce(NOW);
    expect(r).toEqual({ claimed: 1, sent: 1, retried: 0, dead: 0, failed: 0, expired: 0, skipped: 0 });
    expect(fake.sent).toEqual([
      {
        token: 'tok-pay',
        title: 'عنوان',
        body: 'نص',
        data: { notificationId: f.n, kind: 'payment_recorded', tenantId: f.t, studentId: f.s, audience: 'parent' },
        channelId: 'money',
        collapseKey: f.n,
      },
    ]);
    const d = await row(f.id);
    expect(d).toMatchObject({ status: 'sent', attempts: 1, last_error: null });
    expect(d.sent_at.toISOString()).toBe(NOW.toISOString());
    expect(await worker.runOnce(at(3_600_000))).toMatchObject({ claimed: 0 });
  });

  it('staff deliveries use the staff channel and carry no studentId/audience', async () => {
    const a = await tenant();
    const sd = await staffDevice(a.tenantId, a.userId, 'tok-staff');
    const n = await notification(a.tenantId, { staff: true });
    await delivery(a.tenantId, n, sd, { staff: true });
    expect(await worker.runOnce(NOW)).toMatchObject({ claimed: 1, sent: 1 });
    expect(fake.sent[0]).toMatchObject({ channelId: 'staff', data: { notificationId: n, kind: 'pending_registration', tenantId: a.tenantId } });
    expect(Object.keys(fake.sent[0].data).sort()).toEqual(['kind', 'notificationId', 'tenantId']);
  });

  it('what is happening now goes before what was said to everybody earlier, and a batch with room takes both', async () => {
    const a = await tenant();
    const s = await student(a.tenantId);
    const d = await familyDevice(a.tenantId, await code(a.tenantId, s), 'tok');
    const summaries: string[] = [];
    for (let i = 0; i < 3; i++) {
      const n = await notification(a.tenantId, { studentId: s, kind: 'daily_summary' });
      summaries.push(n);
      await delivery(a.tenantId, n, d, { canWait: true, nextAt: at(-60_000 + i) });
    }
    const arrived = await notification(a.tenantId, { studentId: s, kind: 'attendance_present' });
    await delivery(a.tenantId, arrived, d, { nextAt: at(-1_000) });
    const later = await notification(a.tenantId, { studentId: s, kind: 'attendance_absent' });
    await delivery(a.tenantId, later, d, { nextAt: at(1_000) });

    const order = () => fake.sent.map((m) => m.data.notificationId);
    expect(await worker.runOnce(NOW, { limit: 1 })).toMatchObject({ claimed: 1, sent: 1 });
    expect(order()).toEqual([arrived]);
    expect(await worker.runOnce(NOW, { limit: 2 })).toMatchObject({ claimed: 2, sent: 2 });
    expect(order()).toEqual([arrived, summaries[0], summaries[1]]);
    expect(await worker.runOnce(at(1_000), { limit: 50 })).toMatchObject({ claimed: 2, sent: 2 });
    expect(order().slice(3).sort()).toEqual([summaries[2], later].sort());
  });

  describe('Review Focus 2: duplicate pushes after a worker crash or retry', () => {
    it('two concurrent runOnce over 120 due deliveries -> each sent exactly once, one claim id per row', async () => {
      const a = await tenant();
      const s = await student(a.tenantId);
      const c = await code(a.tenantId, s);
      const n = await notification(a.tenantId, { studentId: s });
      const tokens = Array.from({ length: 120 }, (_, i) => `tok-${i}`);
      const devices = await Promise.all(tokens.map((tok) => familyDevice(a.tenantId, c, tok)));
      await Promise.all(devices.map((d) => delivery(a.tenantId, n, d)));
      fake.defaults = { delayMs: 20 };

      const [r1, r2] = await Promise.all([worker.runOnce(NOW, { limit: 60 }), worker.runOnce(NOW, { limit: 60 })]);
      let claimed = r1.claimed + r2.claimed;
      let sent = r1.sent + r2.sent;
      for (let i = 0; i < 5; i++) {
        const r = await worker.runOnce(NOW, { limit: 60 });
        claimed += r.claimed;
        sent += r.sent;
      }
      expect(claimed).toBe(120);
      expect(sent).toBe(120);
      for (const tok of tokens) expect(fake.countFor(tok)).toBe(1);
      const { rows } = await tdb.owner.query('select status, claim_id, attempts from notification_deliveries');
      expect(rows).toHaveLength(120);
      for (const r of rows) expect(r).toMatchObject({ status: 'sent', claim_id: expect.any(String), attempts: 1 });
    });

    it('a crash after send leaves the row leased; after the lease it is resent exactly once with the same collapse key', async () => {
      const f = await one('tok-crash');
      fake.setResult('tok-crash', { ok: true }, { throwAfterRecord: true });
      const r1 = await worker.runOnce(NOW);
      expect(r1).toMatchObject({ claimed: 1, sent: 0 });
      const leased = await row(f.id);
      expect(leased).toMatchObject({ status: 'pending', attempts: 1 });
      expect(leased.claimed_until.toISOString()).toBe(at(120_000).toISOString());

      fake.setResult('tok-crash', { ok: true });
      expect(await worker.runOnce(at(119_000))).toMatchObject({ claimed: 0 });
      expect(await worker.runOnce(at(120_000))).toMatchObject({ claimed: 1, sent: 1 });
      expect(await worker.runOnce(at(3_600_000))).toMatchObject({ claimed: 0 });

      expect(fake.countFor('tok-crash')).toBe(2);
      for (const m of fake.sent) expect(m).toMatchObject({ collapseKey: f.n, data: { notificationId: f.n } });
      const d = await row(f.id);
      expect(d).toMatchObject({ status: 'sent', attempts: 2 });
      expect(leased.claim_id).not.toBe(d.claim_id);
    });

    it("the stale first worker's late ack (old claim id) updates 0 rows", async () => {
      const f = await one('tok-slow');
      fake.setResult('tok-slow', { ok: true }, { delayMs: 500 });
      const p1 = worker.runOnce(NOW);
      while (fake.countFor('tok-slow') === 0) await new Promise((r) => setTimeout(r, 10));
      fake.setResult('tok-slow', { ok: true });
      // A second worker, after the first one's lease, re-claims and acks first.
      expect(await worker.runOnce(at(120_000))).toMatchObject({ claimed: 1, sent: 1 });
      const after2 = await row(f.id);
      const r1 = await p1;
      expect(r1).toMatchObject({ claimed: 1, sent: 0 });
      const final = await row(f.id);
      expect(final).toMatchObject({ status: 'sent', claim_id: after2.claim_id, attempts: 2 });
      expect(final.sent_at.toISOString()).toBe(at(120_000).toISOString());
    });

    it('503 -> now + 30 s with claimed_until cleared; 503 + Retry-After 300 -> now + 300 s; after 8 attempts -> failed', async () => {
      const f = await one('tok-503');
      fake.setResults('tok-503', [
        { ok: false, kind: 'retry', error: 'fcm 503' },
        { ok: false, kind: 'retry', error: 'fcm 503', retryAfterMs: 300_000 },
        { ok: false, kind: 'retry', error: 'fcm 503' },
      ]);
      expect(await worker.runOnce(NOW)).toMatchObject({ claimed: 1, retried: 1 });
      let d = await row(f.id);
      expect(d).toMatchObject({ status: 'pending', attempts: 1, claimed_until: null, last_error: 'fcm 503' });
      expect(d.next_attempt_at.toISOString()).toBe(at(30_000).toISOString());

      // claimed_until is cleared: due again at +30 s, well before the 120 s lease would have run out.
      expect(await worker.runOnce(at(29_000))).toMatchObject({ claimed: 0 });
      expect(await worker.runOnce(at(30_000))).toMatchObject({ claimed: 1, retried: 1 });
      d = await row(f.id);
      expect(d.next_attempt_at.toISOString()).toBe(at(330_000).toISOString());

      let last = { failed: 0 };
      for (let i = 3; i <= 8; i++) {
        d = await row(f.id);
        expect(d.status).toBe('pending');
        last = await worker.runOnce(d.next_attempt_at);
      }
      expect(last).toMatchObject({ claimed: 1, failed: 1, retried: 0 });
      d = await row(f.id);
      expect(d).toMatchObject({ status: 'failed', attempts: 8 });
      expect(fake.countFor('tok-503')).toBe(8);
    });

    it('UNREGISTERED -> dead; the token is cleared on every family and staff device in all tenants; no other delivery to it is attempted', async () => {
      const X = 'tok-dead';
      const A = await one(X);
      await tdb.owner.query('update notification_deliveries set next_attempt_at = $2 where id = $1', [A.id, at(-2000)]);
      // Tenant B: a family device and a staff device with the same token, plus an unrelated token.
      const b = await tenant();
      const bs = await student(b.tenantId);
      const bc = await code(b.tenantId, bs);
      const bFam = await familyDevice(b.tenantId, bc, X);
      const bOther = await familyDevice(b.tenantId, bc, 'tok-other');
      const bStaff = await staffDevice(b.tenantId, b.userId, X);
      const bn = await notification(b.tenantId, { studentId: bs });
      const bsn = await notification(b.tenantId, { staff: true });
      const dB = await delivery(b.tenantId, bn, bFam);
      const dOther = await delivery(b.tenantId, bn, bOther);
      const dS = await delivery(b.tenantId, bsn, bStaff, { staff: true });
      fake.setResult(X, { ok: false, kind: 'dead', error: 'UNREGISTERED' });

      // C11: the second delivery to X is claimed in a later run (limit 1 here).
      expect(await worker.runOnce(NOW, { limit: 1 })).toMatchObject({ claimed: 1, dead: 1 });
      expect(await row(A.id)).toMatchObject({ status: 'dead', last_error: 'UNREGISTERED' });
      const fam = await tdb.owner.query('select id, push_token from family_devices where id = any($1)', [[A.d, bFam, bOther]]);
      expect(Object.fromEntries(fam.rows.map((r) => [r.id, r.push_token]))).toEqual({ [A.d]: null, [bFam]: null, [bOther]: 'tok-other' });
      expect((await tdb.owner.query('select count(*)::int as n from staff_devices where push_token = $1', [X])).rows[0].n).toBe(0);

      expect(await worker.runOnce(NOW)).toMatchObject({ claimed: 3, sent: 1, skipped: 2 });
      expect(fake.countFor(X)).toBe(1);
      expect(fake.countFor('tok-other')).toBe(1);
      expect(await row(dB)).toMatchObject({ status: 'skipped' });
      expect(await row(dS)).toMatchObject({ status: 'skipped' });
      expect(await row(dOther)).toMatchObject({ status: 'sent' });
    });
  });

  it('a notification older than 24 h -> expired, not sent', async () => {
    const f = await one('tok-old', { createdAt: at(-25 * 3_600_000) });
    expect(await worker.runOnce(NOW)).toMatchObject({ claimed: 1, expired: 1, sent: 0 });
    expect(await row(f.id)).toMatchObject({ status: 'expired' });
    expect(fake.sent).toHaveLength(0);
  });

  it('a device revoked after fan-out, or whose code was rotated -> skipped, not sent', async () => {
    const f = await one('tok-revoked');
    await tdb.owner.query('update family_devices set revoked_at = now() where id = $1', [f.d]);
    const g = await one('tok-rotated');
    await tdb.owner.query('update access_codes set active = false where id = $1', [g.c]);
    expect(await worker.runOnce(NOW)).toMatchObject({ claimed: 2, skipped: 2, sent: 0 });
    expect(await row(f.id)).toMatchObject({ status: 'skipped' });
    expect(await row(g.id)).toMatchObject({ status: 'skipped' });
    expect(fake.sent).toHaveLength(0);
  });

  it('fatal -> failed after 1 attempt; the token is kept', async () => {
    const f = await one('tok-fatal');
    fake.setResult('tok-fatal', { ok: false, kind: 'fatal', error: 'INVALID_ARGUMENT: bad ttl' });
    expect(await worker.runOnce(NOW)).toMatchObject({ claimed: 1, failed: 1 });
    expect(await row(f.id)).toMatchObject({ status: 'failed', attempts: 1, last_error: 'INVALID_ARGUMENT: bad ttl' });
    expect(await worker.runOnce(at(3_600_000))).toMatchObject({ claimed: 0 });
    const dev = await tdb.owner.query('select push_token from family_devices where id = $1', [f.d]);
    expect(dev.rows[0].push_token).toBe('tok-fatal');
  });

  it('last_error never contains the token and is at most 500 chars', async () => {
    const token = 'tok-secret-0123456789';
    const f = await one(token);
    fake.setResult(token, { ok: false, kind: 'retry', error: `rejected ${token} ${'x'.repeat(800)} ${token}` });
    await worker.runOnce(NOW);
    const d = await row(f.id);
    expect(d.last_error).not.toContain(token);
    expect(d.last_error.length).toBeLessThanOrEqual(500);
    expect(d.last_error.startsWith('rejected ')).toBe(true);
  });

  describe('C16 breaker: a run where most outcomes are dead stops pruning', () => {
    let logError: jest.SpyInstance;
    beforeEach(() => {
      logError = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    });
    afterEach(() => logError.mockRestore());

    it('12 dead of 12 -> the breaker trips at the 10th outcome: the rest retry, their tokens are kept, one error line without tokens', async () => {
      const fx = await many(Array.from({ length: 12 }, (_, i) => `tok-mass-${i}`));
      for (const f of fx) fake.setResult(f.token, { ok: false, kind: 'dead', error: `UNREGISTERED ${f.token}` });
      const r = await worker.runOnce(NOW);
      expect(r).toMatchObject({ claimed: 12, dead: 9, retried: 3 });
      const left = await tdb.owner.query('select push_token from family_devices where push_token is not null');
      expect(left.rows).toHaveLength(3);
      const rows = await Promise.all(fx.map((f) => row(f.id)));
      expect(rows.filter((d) => d.status === 'dead')).toHaveLength(9);
      const pending = rows.filter((d) => d.status === 'pending');
      expect(pending).toHaveLength(3);
      for (const d of pending) {
        expect(d.claimed_until).toBeNull();
        expect(d.next_attempt_at.getTime()).toBeGreaterThan(NOW.getTime());
        expect(d.last_error).not.toContain('tok-mass');
      }
      const lines = logError.mock.calls.map((c) => c.map(String).join(' '));
      expect(lines.filter((l) => /breaker/i.test(l))).toHaveLength(1);
      expect(lines.join('\n')).not.toContain('tok-mass');
    });

    it('fewer than 10 outcomes never trip it; a minority of dead never trips it', async () => {
      const fx = await many([...Array.from({ length: 4 }, (_, i) => `tok-few-${i}`), ...Array.from({ length: 8 }, (_, i) => `tok-fine-${i}`)]);
      for (const f of fx.slice(0, 4)) fake.setResult(f.token, { ok: false, kind: 'dead', error: 'UNREGISTERED' });
      expect(await worker.runOnce(NOW)).toMatchObject({ claimed: 12, dead: 4, sent: 8, retried: 0 });
      expect(logError.mock.calls.filter((c) => /breaker/i.test(String(c[0])))).toHaveLength(0);
    });
  });

  it('M7: an unexpected error during delivery is logged without the push token', async () => {
    const logError = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    try {
      const token = 'tok-crash-secret-42';
      await one(token);
      jest.spyOn(fake, 'send').mockRejectedValueOnce(new Error(`socket broke while sending to ${token}`));
      await worker.runOnce(NOW);
      const out = logError.mock.calls.map((c) => c.map(String).join(' ')).join('\n');
      expect(out).toContain('failed unexpectedly');
      expect(out).not.toContain(token);
    } finally {
      logError.mockRestore();
    }
  });

  it('the lease passed to the claim function is clamped to 1..3600 s', async () => {
    const f = await one('tok-lease');
    fake.setResult('tok-lease', { ok: true }, { throwAfterRecord: true });
    await worker.runOnce(NOW, { leaseSeconds: 999_999 });
    expect((await row(f.id)).claimed_until.toISOString()).toBe(at(3_600_000).toISOString());
    const g = await one('tok-lease0');
    fake.setResult('tok-lease0', { ok: true }, { throwAfterRecord: true });
    await worker.runOnce(NOW, { leaseSeconds: 0 });
    expect((await row(g.id)).claimed_until.toISOString()).toBe(at(1_000).toISOString());
  });
});

describe('PushScheduler', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let calls = 0;
  let active = 0;
  let maxActive = 0;
  let claimed = 0;
  const spy = {
    runOnce: async (_now: Date, opts?: { limit?: number }) => {
      calls++;
      active++;
      maxActive = Math.max(maxActive, active);
      await new Promise((r) => setTimeout(r, 150));
      active--;
      return { claimed: claimed === -1 ? (opts?.limit ?? 50) : claimed, sent: 0, retried: 0, dead: 0, failed: 0, expired: 0, skipped: 0 };
    },
  };

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb, {
      env: { PUSH_WORKER_ENABLED: true, PUSH_WORKER_INTERVAL_MS: 100 },
      overrides: [{ token: PushWorker, value: spy }],
    }));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);

  it('with the env enabled and a 100 ms interval, runOnce is called at least twice and never concurrently', async () => {
    await new Promise((r) => setTimeout(r, 700));
    expect(calls).toBeGreaterThanOrEqual(2);
    expect(maxActive).toBe(1);
  });

  it('I3: stopAndDrain during a backlog ends the tick loop after the current batch', async () => {
    let n = 0;
    const slow = {
      runOnce: async (_now: Date, opts?: { limit?: number }) => {
        n++;
        await new Promise((r) => setTimeout(r, 150));
        return { claimed: opts?.limit ?? 50, sent: 0, retried: 0, dead: 0, failed: 0, expired: 0, skipped: 0 };
      },
    };
    const env = { PUSH_WORKER_ENABLED: true, PUSH_WORKER_INTERVAL_MS: 10 } as Env;
    const s = new PushScheduler(env, () => Date.now(), slow as unknown as PushWorker);
    s.onApplicationBootstrap();
    await new Promise((r) => setTimeout(r, 60)); // the first batch is in flight
    expect(n).toBe(1);
    const t0 = Date.now();
    await s.onModuleDestroy();
    expect(n).toBe(1);
    expect(Date.now() - t0).toBeLessThan(1000);
  });

  it('a tick loops while claimed === limit, at most 10 times', async () => {
    await app.get(PushScheduler).onModuleDestroy(); // stop the timers; drive ticks by hand
    calls = 0;
    claimed = -1;
    expect(await app.get(PushScheduler).tick()).toBe(10);
    expect(calls).toBe(10);
    calls = 0;
    claimed = 0;
    expect(await app.get(PushScheduler).tick()).toBe(1);
    expect(calls).toBe(1);
    expect(maxActive).toBe(1);
  });
});
