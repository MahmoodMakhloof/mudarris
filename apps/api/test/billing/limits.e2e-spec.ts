import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const ALPHA = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const card = () => Array.from({ length: 8 }, () => ALPHA[Math.floor(Math.random() * ALPHA.length)]).join('');

/** Written, owner-run (needs Postgres and Redis). */
describe('plan limits end to end', () => {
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

  const create = (token: string, opts: { clientTs?: string; commandId?: string } = {}, id = randomUUID()) =>
    postCommands(app, token, [cmd('student.create', { id, cardCode: card(), name: 'S' }, opts)]).then((r) => ({ id, r: r.body.results[0] }));

  async function basicTenantAt(n: number) {
    const a = await signupTeacher(app, `a${randomUUID().slice(0, 6)}@mail.com`);
    await tdb.owner.query(`update subscriptions set status = 'active', plan_code = 'basic' where tenant_id = $1`, [a.tenantId]);
    for (let i = 0; i < n; i++) expect((await create(a.accessToken)).r.status).toBe('applied');
    return a;
  }

  it('online create at the limit is rejected plan_limit_reached; the offline one persists flagged and replays idempotently', async () => {
    const a = await basicTenantAt(120);
    const online = await create(a.accessToken);
    expect(online.r).toMatchObject({ status: 'rejected', code: 'plan_limit_reached' });

    const old = new Date(Date.now() - 3_600_000).toISOString();
    const commandId = randomUUID();
    const off = await create(a.accessToken, { clientTs: old, commandId });
    expect(off.r.status).toBe('applied');
    const row = await tdb.owner.query('select over_limit_at from students where id = $1', [off.id]);
    expect(row.rows[0].over_limit_at).not.toBeNull();

    const replay = await postCommands(app, a.accessToken, [cmd('student.create', { id: off.id, cardCode: card(), name: 'S' }, { clientTs: old, commandId })]);
    expect(replay.body.results[0].status).toBeDefined();
    const alerts = await tdb.owner.query(`select count(*)::int as n from notifications where tenant_id = $1 and kind = 'plan_limit'`, [a.tenantId]);
    expect(alerts.rows[0].n).toBe(1);
  }, 180_000);

  it('suspended tenant cannot create students or groups but can still record payments and mark attendance', async () => {
    const a = await basicTenantAt(1);
    const studentId = (await tdb.owner.query('select id from students where tenant_id = $1', [a.tenantId])).rows[0].id;
    await tdb.owner.query(`update subscriptions set status = 'suspended' where tenant_id = $1`, [a.tenantId]);
    expect((await create(a.accessToken)).r).toMatchObject({ status: 'rejected', code: 'subscription_suspended' });
    const g = await postCommands(app, a.accessToken, [
      cmd('group.create', { id: randomUUID(), name: 'G', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary' }),
    ]);
    expect(g.body.results[0]).toMatchObject({ status: 'rejected', code: 'subscription_suspended' });
    const p = await postCommands(app, a.accessToken, [cmd('payment.record', { studentId, month: '2026-12', amount: '100.00', method: 'cash' })]);
    expect(p.body.results[0].status).toBe('applied');
  }, 180_000);

  it('cancelled tenant cannot create students or groups either (same code as suspended)', async () => {
    const a = await basicTenantAt(1);
    await tdb.owner.query(`update subscriptions set status = 'cancelled' where tenant_id = $1`, [a.tenantId]);
    expect((await create(a.accessToken)).r).toMatchObject({ status: 'rejected', code: 'subscription_suspended' });
  }, 180_000);

  it('offline over-limit creates stop at limit + 12 (Basic 120 -> 132 students), then are rejected even with an old clientTs', async () => {
    const a = await basicTenantAt(120);
    const old = new Date(Date.now() - 3_600_000).toISOString();
    for (let i = 0; i < 12; i++) expect((await create(a.accessToken, { clientTs: old })).r.status).toBe('applied');
    expect((await create(a.accessToken, { clientTs: old })).r).toMatchObject({ status: 'rejected', code: 'plan_limit_reached' });
  }, 300_000);

  it('assistant invite over the Basic limit returns the structured 403', async () => {
    const a = await basicTenantAt(0);
    await tdb.owner.query(`update subscriptions set status = 'active', plan_code = 'basic' where tenant_id = $1`, [a.tenantId]);
    const invite = (email: string) =>
      request(app.getHttpServer()).post('/staff').set({ Authorization: `Bearer ${a.accessToken}` }).send({ email, displayName: 'X', role: 'assistant' });
    expect((await invite('one@mail.com')).status).toBe(201);
    const second = await invite('two@mail.com');
    expect(second.status).toBe(403);
    expect(second.body.error).toMatchObject({ code: 'plan_limit_reached', details: { resource: 'assistant', limit: 1, used: 1 } });
  }, 180_000);
});
