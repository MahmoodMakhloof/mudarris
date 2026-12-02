import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { loadEnv } from '../../src/config/env';
import { RetentionJob } from '../../src/jobs/retention.job';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { invoiceOf, seedBillableStudent, currentCairoMonth } from '../support/money';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const DAY = 86_400_000;

/** Phase 2d Task 10: the retention job. */
describe('retention job', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let job: RetentionJob;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
    redis = new Redis(loadEnv().REDIS_URL);
    job = app.get(RetentionJob);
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

  const ago = (days: number) => new Date(Date.now() - days * DAY);
  const count = async (sql: string, args: unknown[] = []) => Number((await tdb.owner.query(sql, args)).rows[0].n);

  async function tenant(email: string) {
    return signupTeacher(app, email);
  }
  async function syncCommand(t: string, userId: string, receivedAt: Date): Promise<string> {
    const id = randomUUID();
    await tdb.owner.query(
      `insert into sync_commands(tenant_id, command_id, type, payload_hash, actor_id, client_ts, received_at, status, result)
       values ($1, $2, 'x', '\\x00', $3, now(), $4, 'applied', '{}')`,
      [t, id, userId, receivedAt],
    );
    return id;
  }
  async function notification(t: string, createdAt: Date, withDelivery = true): Promise<string> {
    const n = randomUUID();
    await tdb.owner.query(
      `insert into notifications(id, tenant_id, recipient, permission, kind, title, body, dedupe_key, created_at)
       values ($1, $2, 'staff', 'students.view', 'pending_registration', 't', 'b', $3, $4)`,
      [n, t, `k-${n}`, createdAt],
    );
    if (withDelivery) {
      await tdb.owner.query(
        "insert into notification_deliveries(id, tenant_id, notification_id, target, device_id) values ($1, $2, $3, 'staff_device', $4)",
        [randomUUID(), t, n, randomUUID()],
      );
    }
    return n;
  }
  const retentionAudits = () => count("select count(*) as n from audit_log where action = 'retention.pruned'");

  it('prunes sync_commands older than 90 days only, across tenants', async () => {
    const a = await tenant('a@mail.com');
    const b = await tenant('b@mail.com');
    await tdb.owner.query('delete from sync_commands');
    const [oldA, newA, oldB, newB] = [
      await syncCommand(a.tenantId, a.userId, ago(91)),
      await syncCommand(a.tenantId, a.userId, ago(89)),
      await syncCommand(b.tenantId, b.userId, ago(91)),
      await syncCommand(b.tenantId, b.userId, ago(89)),
    ];
    const r = await job.runOnce(new Date());
    expect(r).toEqual({ syncCommands: 2, notifications: 0, resetTokens: 0 });
    const left = (await tdb.owner.query('select command_id from sync_commands order by command_id')).rows.map((x) => x.command_id).sort();
    expect(left).toEqual([newA, newB].sort());
    expect(left).not.toContain(oldA);
    expect(left).not.toContain(oldB);
  });

  it('prunes notifications older than 180 days only, and their deliveries cascade', async () => {
    const a = await tenant('a@mail.com');
    const b = await tenant('b@mail.com');
    const oldN = [await notification(a.tenantId, ago(181)), await notification(b.tenantId, ago(181))];
    const newN = [await notification(a.tenantId, ago(179)), await notification(b.tenantId, ago(179))];
    const r = await job.runOnce(new Date());
    expect(r).toEqual({ syncCommands: 0, notifications: 2, resetTokens: 0 });
    const left = (await tdb.owner.query('select id from notifications')).rows.map((x) => x.id).sort();
    expect(left).toEqual(newN.sort());
    const deliveries = (await tdb.owner.query('select notification_id from notification_deliveries')).rows.map((x) => x.notification_id).sort();
    expect(deliveries).toEqual(newN.sort());
    expect(oldN.some((id) => deliveries.includes(id))).toBe(false);
  });

  it('prunes password reset tokens expired more than 1 day ago', async () => {
    const a = await tenant('a@mail.com');
    const tok = async (expiresAt: Date) =>
      tdb.owner.query('insert into password_reset_tokens(id, user_id, token_hash, expires_at) values ($1, $2, $3, $4)', [randomUUID(), a.userId, randomUUID().replace(/-/g, ''), expiresAt]);
    await tok(ago(2));
    await tok(new Date(Date.now() - DAY / 2));
    await tok(new Date(Date.now() + DAY));
    const r = await job.runOnce(new Date());
    expect(r.resetTokens).toBe(1);
    expect(await count('select count(*) as n from password_reset_tokens')).toBe(2);
  });

  it('the functions enforce the floors whatever p_before is: nothing newer than 90 / 180 days goes', async () => {
    const a = await tenant('a@mail.com');
    await tdb.owner.query('delete from sync_commands');
    await syncCommand(a.tenantId, a.userId, ago(89));
    await syncCommand(a.tenantId, a.userId, ago(1));
    await notification(a.tenantId, ago(179));
    await notification(a.tenantId, ago(1));
    const client = await tdb.app.connect();
    try {
      const s = await client.query("select prune_sync_commands(now() + interval '1 year', 10000) as n");
      const n = await client.query("select prune_notifications(now() + interval '1 year', 10000) as n");
      expect([s.rows[0].n, n.rows[0].n]).toEqual([0, 0]);
    } finally {
      client.release();
    }
    expect(await count('select count(*) as n from sync_commands')).toBe(2);
    expect(await count('select count(*) as n from notifications')).toBe(2);
  });

  it('the app role still cannot DELETE sync_commands or notifications directly', async () => {
    const client = await tdb.app.connect();
    try {
      await expect(client.query('delete from sync_commands')).rejects.toMatchObject({ code: '42501' });
      await expect(client.query('delete from notifications')).rejects.toMatchObject({ code: '42501' });
    } finally {
      client.release();
    }
  });

  it('batches: 5000 per call, loops until a short batch', async () => {
    const a = await tenant('a@mail.com');
    await tdb.owner.query('delete from sync_commands');
    await tdb.owner.query(
      `insert into sync_commands(tenant_id, command_id, type, payload_hash, actor_id, client_ts, received_at, status, result)
       select $1, gen_random_uuid(), 'x', '\\x00', $2, now(), now() - interval '100 days', 'applied', '{}' from generate_series(1, 5200)`,
      [a.tenantId, a.userId],
    );
    expect((await job.runOnce(new Date())).syncCommands).toBe(5200);
    expect(await count('select count(*) as n from sync_commands')).toBe(0);
  });

  it('a rerun finds nothing: zeros and no second audit row; the first run wrote one system row with the counts', async () => {
    const a = await tenant('a@mail.com');
    await tdb.owner.query('delete from sync_commands');
    await syncCommand(a.tenantId, a.userId, ago(91));
    await notification(a.tenantId, ago(181));
    await job.runOnce(new Date());
    expect(await retentionAudits()).toBe(1);
    const row = (await tdb.owner.query("select tenant_id, actor_type, data from audit_log where action = 'retention.pruned'")).rows[0];
    expect(row).toMatchObject({ tenant_id: null, actor_type: 'system', data: { syncCommands: 1, notifications: 1, resetTokens: 0 } });
    expect(await job.runOnce(new Date())).toEqual({ syncCommands: 0, notifications: 0, resetTokens: 0 });
    expect(await retentionAudits()).toBe(1);
  });

  it('never touches the change feed', async () => {
    const a = await tenant('a@mail.com');
    await seedBillableStudent(app, a.accessToken, { price: '100.00' });
    const before = await count('select count(*) as n from sync_changes');
    expect(before).toBeGreaterThan(0);
    await tdb.owner.query("update sync_commands set received_at = now() - interval '200 days'");
    await job.runOnce(new Date());
    expect(await count('select count(*) as n from sync_commands')).toBe(0);
    expect(await count('select count(*) as n from sync_changes')).toBe(before);
  });

  it('replay after pruning: a payment.record resent with the same command id adds no second payment event (already_exists)', async () => {
    const a = await tenant('a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    const month = currentCairoMonth();
    const c = cmd('payment.record', { studentId, month, amount: '100.00', method: 'cash' });
    expect((await postCommands(app, a.accessToken, [c])).body.results[0]).toMatchObject({ status: 'applied' });
    const events = () => count('select count(*) as n from payment_events where tenant_id = $1', [a.tenantId]);
    expect(await events()).toBe(1);
    const inv = await invoiceOf(tdb, a.tenantId, studentId, month);
    await tdb.owner.query("update sync_commands set received_at = now() - interval '91 days' where command_id = $1", [c.commandId]);
    expect((await job.runOnce(new Date())).syncCommands).toBeGreaterThanOrEqual(1);
    expect(await count('select count(*) as n from sync_commands where command_id = $1', [c.commandId])).toBe(0);
    const again = (await postCommands(app, a.accessToken, [c])).body.results[0];
    expect(again).toMatchObject({ status: 'rejected', code: 'already_exists' });
    expect(await events()).toBe(1);
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toEqual(inv);
  });

  it('attendance.mark resent after pruning converges on the same natural-key row', async () => {
    const a = await tenant('a@mail.com');
    const { studentId, groupId } = await seedBillableStudent(app, a.accessToken, { price: '100.00' });
    const c = cmd('attendance.mark', { studentId, groupId, date: '2026-12-01', status: 'present' });
    expect((await postCommands(app, a.accessToken, [c])).body.results[0]).toMatchObject({ status: 'applied' });
    await tdb.owner.query("update sync_commands set received_at = now() - interval '91 days'");
    await job.runOnce(new Date());
    expect(await count('select count(*) as n from sync_commands')).toBe(0);
    expect((await postCommands(app, a.accessToken, [c])).body.results[0]).toMatchObject({ status: 'applied' });
    expect(await count('select count(*) as n from attendance where tenant_id = $1', [a.tenantId])).toBe(1);
  });
});
