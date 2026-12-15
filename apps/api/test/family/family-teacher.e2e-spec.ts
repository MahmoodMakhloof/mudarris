import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { deepKeys, familyGet, familyToken } from '../support/family';
import { cmd, postCommands, signupTeacher } from '../support/sync';

describe('GET /family/teacher', () => {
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

  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const slogan = 'العلم نور — الرياضيات سهلة';

  async function seed() {
    const a = await signupTeacher(app, 'a@mail.com');
    const s = (await request(app.getHttpServer()).post('/students').set(bearer(a.accessToken)).send({ name: 'Omar' })).body as { id: string };
    const r = await postCommands(app, a.accessToken, [
      cmd('profile.patch', { fields: { honorific: 'miss', gender: 'female', subjects: ['math', 'physics'], gradesTaught: ['1st_secondary'], slogan, contactPhone: '01012345678' } }),
      cmd('teacher_link.set', { platform: 'youtube', url: 'https://youtube.com/x', sortOrder: 2 }),
      cmd('teacher_link.set', { platform: 'facebook', url: 'https://facebook.com/x', sortOrder: 1 }),
    ]);
    expect(r.body.results.map((x: { status: string }) => x.status)).toEqual(['applied', 'applied', 'applied']);
    await request(app.getHttpServer()).put('/profile/slug').set(bearer(a.accessToken)).send({ slug: 'miss-nour' }).expect(200);
    return { a, s };
  }

  it('returns the branding view for both scopes, Arabic text verbatim, no billing keys', async () => {
    const { a, s } = await seed();
    const expected = {
      tenantId: a.tenantId,
      slug: 'miss-nour',
      displayName: 'Teacher',
      honorific: 'miss',
      gender: 'female',
      subjects: ['math', 'physics'],
      gradesTaught: ['1st_secondary'],
      slogan,
      bio: null,
      contactPhone: '01012345678',
      links: [
        { platform: 'facebook', url: 'https://facebook.com/x' },
        { platform: 'youtube', url: 'https://youtube.com/x' },
      ],
      branding: { logoUrl: null, accentColor: '#C9A45C' },
      timezone: 'Africa/Cairo',
    };
    for (const scope of ['parent', 'student'] as const) {
      const t = await familyToken(app, a.accessToken, s.id, scope);
      const r = await familyGet(app, t, '/family/teacher');
      expect(r.status).toBe(200);
      expect(r.body).toEqual(expected);
      expect(r.text).toContain(slogan);
      const keys = deepKeys(r.body);
      for (const k of ['billDay', 'graceDays', 'billing', 'status', 'registrationOpen', 'currency']) expect(keys).not.toContain(k);
    }
  });

  it('ETag: 304 on match, new ETag after a profile change', async () => {
    const { a, s } = await seed();
    const t = await familyToken(app, a.accessToken, s.id, 'parent');
    const r1 = await familyGet(app, t, '/family/teacher');
    expect(r1.headers.etag).toMatch(/^"f1\.[A-Za-z0-9_-]{22}"$/);
    const r2 = await familyGet(app, t, '/family/teacher', { 'If-None-Match': r1.headers.etag });
    expect(r2.status).toBe(304);
    await postCommands(app, a.accessToken, [cmd('profile.patch', { fields: { slogan: 'new' } })]);
    const r3 = await familyGet(app, t, '/family/teacher', { 'If-None-Match': r1.headers.etag });
    expect(r3.status).toBe(200);
    expect(r3.body.slogan).toBe('new');
    expect(r3.headers.etag).not.toBe(r1.headers.etag);
  });

  it('rejects unknown query keys', async () => {
    const { a, s } = await seed();
    const t = await familyToken(app, a.accessToken, s.id, 'parent');
    expect((await familyGet(app, t, '/family/teacher?tenantId=x')).status).toBe(400);
  });
});
