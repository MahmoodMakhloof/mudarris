import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { familyGet, familyToken } from '../support/family';
import { cmd, postCommands, signupTeacher } from '../support/sync';

function png(width: number, height: number): Buffer {
  const b = Buffer.alloc(1024);
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]).copy(b, 0);
  b.writeUInt32BE(13, 8);
  b.write('IHDR', 12, 'latin1');
  b.writeUInt32BE(width, 16);
  b.writeUInt32BE(height, 20);
  b[24] = 8;
  b[25] = 6;
  return b;
}

describe('family teacher branding', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  const APP_WEB_URL = loadEnv().APP_WEB_URL;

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

  async function seed() {
    const a = await signupTeacher(app, 'a@mail.com');
    const s = (await http().post('/students').set(bearer(a.accessToken)).send({ name: 'Omar' })).body as { id: string };
    return { a, tok: await familyToken(app, a.accessToken, s.id, 'parent') };
  }

  it('defaults: no logo -> logoUrl null, accentColor is the brand green hex', async () => {
    const { tok } = await seed();
    const r = await familyGet(app, tok, '/family/teacher');
    expect(r.body.branding).toEqual({ logoUrl: null, accentColor: '#0B7A5C' });
  });

  it("after a logo upload and accent:'cyan': accentColor #097995 and an absolute APP_WEB_URL logo URL", async () => {
    const { a, tok } = await seed();
    await http().put('/profile/slug').set(bearer(a.accessToken)).send({ slug: 'mr-brand' }).expect(200);
    const up = await http().post('/profile/media/logo').set(bearer(a.accessToken)).set('Content-Type', 'image/png').send(png(256, 256));
    expect(up.status).toBe(200);
    const r0 = await postCommands(app, a.accessToken, [cmd('profile.patch', { fields: { accent: 'cyan' } })]);
    expect(r0.body.results[0].status).toBe('applied');

    for (const path of ['/family/teacher', '/family/home']) {
      const r = await familyGet(app, tok, path);
      expect(r.status).toBe(200);
      const branding = path === '/family/teacher' ? r.body.branding : r.body.teacher.branding;
      expect(branding.accentColor).toBe('#097995');
      expect(branding.logoUrl).toBe(`${APP_WEB_URL}/api/public/t/mr-brand/media/logo?v=${up.body.version}`);
      expect(branding.logoUrl.startsWith(APP_WEB_URL)).toBe(true);
    }
  });

  it('a logo without a slug has no public URL: logoUrl null', async () => {
    const { a, tok } = await seed();
    const up = await http().post('/profile/media/logo').set(bearer(a.accessToken)).set('Content-Type', 'image/png').send(png(256, 256));
    expect(up.status).toBe(200);
    expect((await familyGet(app, tok, '/family/teacher')).body.branding.logoUrl).toBeNull();
  });
});
