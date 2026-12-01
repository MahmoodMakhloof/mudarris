import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { signupTeacher, staffSession } from '../support/sync';

const NOW = Date.parse('2026-12-10T08:00:00.000Z');
const DAY = 86_400_000;

/** GET /exams/lan-secret and POST /exams/lan-secret/rotate: the per-tenant LAN exam HMAC secret. */
describe('exam LAN secret', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let now = NOW;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { overrides: [{ token: CLOCK, value: () => now }] }));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    now = NOW;
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const get = (token: string) => request(app.getHttpServer()).get('/exams/lan-secret').set({ Authorization: `Bearer ${token}` });
  const rotate = (token: string) => request(app.getHttpServer()).post('/exams/lan-secret/rotate').set({ Authorization: `Bearer ${token}` });
  const rows = async (tenantId: string) =>
    (await tdb.owner.query('select version, secret_enc, retired_at from exam_lan_secrets where tenant_id = $1 order by version', [tenantId])).rows as { version: number; secret_enc: string; retired_at: Date | null }[];

  it('lazily creates version 1 once, even for concurrent first GETs; the secret is never stored in clear', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const [r1, r2] = await Promise.all([get(a.accessToken), get(a.accessToken)]);
    expect(r1.status).toBe(200);
    expect(r2.status).toBe(200);
    expect(r1.headers['cache-control']).toBe('no-store');
    expect(r1.body).toEqual({ current: { version: 1, secret: expect.stringMatching(/^[A-Za-z0-9_-]{43}$/) }, previous: null });
    expect(r2.body).toEqual(r1.body);
    expect(Buffer.from(r1.body.current.secret, 'base64url')).toHaveLength(32);
    const stored = await rows(a.tenantId);
    expect(stored).toHaveLength(1);
    expect(stored[0].secret_enc).not.toContain(r1.body.current.secret);
    expect(stored[0].secret_enc).not.toContain(Buffer.from(r1.body.current.secret, 'base64url').toString('base64'));
    // Stable across reads.
    expect((await get(a.accessToken)).body).toEqual(r1.body);
  });

  it('each tenant has its own secret', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    const [ra, rb] = [await get(a.accessToken), await get(b.accessToken)];
    expect(ra.body.current.version).toBe(1);
    expect(rb.body.current.version).toBe(1);
    expect(ra.body.current.secret).not.toBe(rb.body.current.secret);
  });

  it('rotate keeps the old version valid for 24 h, then drops it; audit never carries a secret', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const v1 = (await get(a.accessToken)).body.current;
    now = NOW + 60_000;
    const rot = await rotate(a.accessToken);
    expect(rot.status).toBe(200);
    expect(rot.headers['cache-control']).toBe('no-store');
    expect(rot.body).toEqual({
      current: { version: 2, secret: expect.stringMatching(/^[A-Za-z0-9_-]{43}$/) },
      previous: { version: 1, secret: v1.secret, validUntil: new Date(NOW + 60_000 + DAY).toISOString() },
    });
    expect(rot.body.current.secret).not.toBe(v1.secret);
    expect((await get(a.accessToken)).body).toEqual(rot.body);

    now = NOW + 60_000 + DAY;
    expect((await get(a.accessToken)).body.previous).toBeNull(); // validUntil is exclusive
    now = NOW + 60_000 + DAY + 1_000;
    expect((await get(a.accessToken)).body).toEqual({ current: rot.body.current, previous: null });

    const audits = (await tdb.owner.query("select actor_id, entity, data from audit_log where action = 'exam_lan_secret.rotated'")).rows;
    expect(audits).toEqual([{ actor_id: a.userId, entity: 'exam_lan_secret', data: { fromVersion: 1, toVersion: 2 } }]);
    const all = JSON.stringify((await tdb.owner.query('select * from audit_log')).rows);
    expect(all).not.toContain(v1.secret);
    expect(all).not.toContain(rot.body.current.secret);
  });

  it('rotate before any GET creates version 1 then rotates it', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const rot = await rotate(a.accessToken);
    expect(rot.status).toBe(200);
    expect(rot.body.current.version).toBe(2);
    expect(rot.body.previous.version).toBe(1);
  });

  it('two concurrent rotates serialise to versions 2 and 3 (never a 500)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const v1 = (await get(a.accessToken)).body.current;
    const [x, y] = await Promise.all([rotate(a.accessToken), rotate(a.accessToken)]);
    expect([x.status, y.status]).toEqual([200, 200]);
    const [first, second] = [x.body, y.body].sort((p, q) => p.current.version - q.current.version);
    expect(first.current.version).toBe(2);
    expect(first.previous).toMatchObject({ version: 1, secret: v1.secret });
    expect(second.current.version).toBe(3);
    expect(second.previous).toMatchObject({ version: 2, secret: first.current.secret });
    const stored = await rows(a.tenantId);
    expect(stored.map((r) => [r.version, r.retired_at === null])).toEqual([[1, false], [2, false], [3, true]]);
    expect(Number((await tdb.owner.query("select count(*) from audit_log where action = 'exam_lan_secret.rotated'")).rows[0].count)).toBe(2);
  });

  it('permissions: assistant preset cannot GET; a supervisor without manage_settings cannot rotate', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const assistant = await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant' });
    expect((await get(assistant)).status).toBe(403);
    const runner = await staffSession(app, a.accessToken, { email: 'sv@mail.com', role: 'supervisor', permissions: ['run_exams'] });
    expect((await get(runner)).status).toBe(200);
    expect((await rotate(runner)).status).toBe(403);
    expect((await rows(a.tenantId)).map((r) => r.version)).toEqual([1]);
    const settings = await staffSession(app, a.accessToken, { email: 'ms@mail.com', role: 'cashier', permissions: ['manage_settings'] });
    expect((await rotate(settings)).status).toBe(200);
  });

  it('R10: rotate returns the secrets only to a caller who may read them (run_exams or owner)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const v1 = (await get(a.accessToken)).body.current;
    const settings = await staffSession(app, a.accessToken, { email: 'ms@mail.com', role: 'cashier', permissions: ['manage_settings'] });
    const blind = await rotate(settings);
    expect(blind.status).toBe(200);
    expect(blind.headers['cache-control']).toBe('no-store');
    expect(blind.body).toEqual({ current: { version: 2 }, previous: { version: 1, validUntil: expect.any(String) } });
    expect(JSON.stringify(blind.body)).not.toContain(v1.secret);

    const both = await staffSession(app, a.accessToken, { email: 'both@mail.com', role: 'cashier', permissions: ['manage_settings', 'run_exams'] });
    const seen = await rotate(both);
    expect(seen.body).toEqual({
      current: { version: 3, secret: expect.stringMatching(/^[A-Za-z0-9_-]{43}$/) },
      previous: { version: 2, secret: expect.stringMatching(/^[A-Za-z0-9_-]{43}$/), validUntil: expect.any(String) },
    });
    expect((await get(a.accessToken)).body).toEqual(seen.body);
  });
});
