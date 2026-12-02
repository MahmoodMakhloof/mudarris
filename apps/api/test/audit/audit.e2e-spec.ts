import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

describe('audit log', () => {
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
  interface Row {
    action: string;
    tenant_id: string | null;
    actor_id: string | null;
    data: { email?: string; family_id?: string };
  }
  const rows = async () =>
    (await tdb.owner.query('select * from audit_log order by at, id')).rows as Row[];

  it('records signup, failed login, login in order with actor ids', async () => {
    const su = await http()
      .post('/auth/signup')
      .send({ email: 'ahmed@mail.com', password: 'secret123', displayName: 'Ahmed', teacherName: 'Mr Ahmed' , acceptTerms: true })
      .expect(201);
    await http().post('/auth/login').send({ email: ' Ahmed@Mail.com', password: 'wrongpass1' }).expect(401);
    await http().post('/auth/login').send({ email: 'ahmed@mail.com', password: 'secret123' }).expect(200);

    const r = await rows();
    expect(r.map((x) => x.action)).toEqual(['auth.signup', 'auth.login_failed', 'auth.login']);
    expect(r[0].actor_id).toBe(su.body.user.id);
    expect(r[0].tenant_id).toBe(su.body.tenant.id);
    expect(r[1].actor_id).toBeNull();
    expect(r[1].tenant_id).toBeNull();
    expect(r[1].data).toEqual({ email: 'ahmed@mail.com' });
    expect(JSON.stringify(r[1].data)).not.toContain('wrongpass1');
    expect(r[2].actor_id).toBe(su.body.user.id);
    expect(r[2].tenant_id).toBe(su.body.tenant.id);
  });

  it('records password_changed (only on success) and logout with tenant and actor', async () => {
    const su = await http()
      .post('/auth/signup')
      .send({ email: 'a@mail.com', password: 'secret123', displayName: 'A', teacherName: 'T' , acceptTerms: true })
      .expect(201);
    const auth = { Authorization: `Bearer ${su.body.accessToken}` };
    const body = { newPassword: 'brandnew123', refreshToken: su.body.refreshToken };
    await http().post('/auth/change-password').set(auth).send({ ...body, currentPassword: 'wrong-wrong' }).expect(400);
    await http().post('/auth/change-password').set(auth).send({ ...body, currentPassword: 'secret123' }).expect(204);
    await http().post('/auth/logout').send({ refreshToken: su.body.refreshToken }).expect(204);
    await http().post('/auth/logout').send({ refreshToken: 'unknown-token' }).expect(204);

    const r = (await rows()).filter((x) => x.action !== 'auth.signup');
    expect(r.map((x) => x.action)).toEqual(['auth.password_changed', 'auth.logout']);
    for (const x of r) {
      expect(x.tenant_id).toBe(su.body.tenant.id);
      expect(x.actor_id).toBe(su.body.user.id);
    }
    expect(r[1].data.family_id).toEqual(expect.any(String));
    expect(JSON.stringify(r)).not.toContain('brandnew123');
  });

  it('records token_reused for the owner tenant even though the request 401s', async () => {
    const su = await http()
      .post('/auth/signup')
      .send({ email: 'a@mail.com', password: 'secret123', displayName: 'A', teacherName: 'T' , acceptTerms: true })
      .expect(201);
    const old = su.body.refreshToken;
    await http().post('/auth/refresh').send({ refreshToken: old }).expect(200);
    await http().post('/auth/refresh').send({ refreshToken: old }).expect(401);
    const r = (await rows()).filter((x) => x.action === 'auth.token_reused');
    expect(r).toHaveLength(1);
    expect(r[0].tenant_id).toBe(su.body.tenant.id);
    expect(r[0].actor_id).toBe(su.body.user.id);
    expect(r[0].data.family_id).toEqual(expect.any(String));
  });
});
