import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

describe('students', () => {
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
  async function signup(email: string) {
    const r = await http().post('/auth/signup').send({ email, password: 'secret123', displayName: 'Owner', teacherName: 'T' , acceptTerms: true });
    return r.body as { accessToken: string; tenant: { id: string } };
  }

  it('creates a student with card code and both active access codes; isolated per tenant', async () => {
    const a = await signup('a@mail.com');
    const b = await signup('b@mail.com');
    const res = await http().post('/students').set(bearer(a.accessToken)).send({ name: 'Omar' });
    expect(res.status).toBe(201);
    expect(res.body.name).toBe('Omar');
    expect(res.body.cardCode).toMatch(/^[0-9A-HJKMNP-TV-Z]{8}$/);

    const rows = await tdb.owner.query('select scope, active from access_codes where student_id=$1 order by scope', [res.body.id]);
    expect(rows.rows).toEqual([
      { scope: 'parent', active: true },
      { scope: 'student', active: true },
    ]);

    const listA = await http().get('/students').set(bearer(a.accessToken));
    expect(listA.body.map((s: { id: string }) => s.id)).toEqual([res.body.id]);
    const listB = await http().get('/students').set(bearer(b.accessToken));
    expect(listB.body).toEqual([]);

    expect((await http().get(`/students/${res.body.id}`).set(bearer(a.accessToken))).body.name).toBe('Omar');
    const cross = await http().get(`/students/${res.body.id}`).set(bearer(b.accessToken));
    expect(cross.status).toBe(404);
    expect(cross.body.error.code).toBe('not_found');
    expect((await http().get('/students/not-a-uuid').set(bearer(a.accessToken))).status).toBe(404);
  });

  it('validates the name and requires edit_students', async () => {
    const a = await signup('a@mail.com');
    expect((await http().post('/students').set(bearer(a.accessToken)).send({ name: '' })).status).toBe(400);
    expect((await http().post('/students').send({ name: 'x' })).status).toBe(401);
  });
});
