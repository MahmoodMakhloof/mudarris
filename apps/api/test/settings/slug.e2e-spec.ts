import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { signupTeacher } from '../support/sync';

describe('slug history (90-day hold) and GET /public/slug-available', () => {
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
  const setSlug = (token: string, slug: string) => http().put('/profile/slug').set(bearer(token)).send({ slug });
  const history = async () =>
    (await tdb.owner.query('select old_slug, owner_tenant_id from tenant_slug_history order by old_slug')).rows;
  const available = (slug: string) => http().get('/public/slug-available').query({ slug });

  it('a rename records the old slug in history for the renaming tenant', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    expect((await setSlug(a.accessToken, 'mr-a')).status).toBe(200);
    expect(await history()).toEqual([]);
    expect((await setSlug(a.accessToken, 'mr-b')).status).toBe(200);
    expect(await history()).toEqual([{ old_slug: 'mr-a', owner_tenant_id: a.tenantId }]);
  });

  it('another tenant cannot take a held slug within 90 days; after the hold it can and the row is gone', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    await setSlug(a.accessToken, 'mr-a').expect(200);
    await setSlug(a.accessToken, 'mr-b').expect(200);

    const held = await setSlug(b.accessToken, 'mr-a');
    expect(held.status).toBe(409);
    expect(held.body.error.code).toBe('slug_taken');
    await tdb.owner.query("update tenant_slug_history set changed_at = now() - interval '89 days'");
    expect((await setSlug(b.accessToken, 'mr-a')).status).toBe(409);

    await tdb.owner.query("update tenant_slug_history set changed_at = now() - interval '91 days'");
    const ok = await setSlug(b.accessToken, 'mr-a');
    expect(ok.status).toBe(200);
    expect(ok.body).toEqual({ slug: 'mr-a' });
    expect(await history()).toEqual([]);
  });

  it('the same tenant can reclaim its own old slug; the history row is removed and the new old slug recorded', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    await setSlug(a.accessToken, 'mr-a').expect(200);
    await setSlug(a.accessToken, 'mr-b').expect(200);
    const back = await setSlug(a.accessToken, 'mr-a');
    expect(back.status).toBe(200);
    expect(await history()).toEqual([{ old_slug: 'mr-b', owner_tenant_id: a.tenantId }]);
    // setting the current slug again is a no-op for history
    await setSlug(a.accessToken, 'mr-a').expect(200);
    expect(await history()).toEqual([{ old_slug: 'mr-b', owner_tenant_id: a.tenantId }]);
  });

  it('one tenant holds at most 3 old slugs: a 4th rename away is 409 slug_change_limit until a hold expires; reclaiming is always allowed', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    for (const s of ['mr-1a', 'mr-2a', 'mr-3a', 'mr-4a']) await setSlug(a.accessToken, s).expect(200);
    // holds mr-1a, mr-2a, mr-3a; current mr-4a
    const blocked = await setSlug(a.accessToken, 'mr-5a');
    expect([blocked.status, blocked.body.error.code]).toEqual([409, 'slug_change_limit']);
    // nothing changed
    expect((await tdb.owner.query('select slug from tenants where id = $1', [a.tenantId])).rows[0].slug).toBe('mr-4a');
    expect((await history()).map((h) => h.old_slug)).toEqual(['mr-1a', 'mr-2a', 'mr-3a']);
    // going back to one of its own held addresses frees a hold, so it is allowed (and holds stay at 3)
    await setSlug(a.accessToken, 'mr-2a').expect(200);
    expect((await history()).map((h) => h.old_slug)).toEqual(['mr-1a', 'mr-3a', 'mr-4a']);
    expect((await setSlug(a.accessToken, 'mr-5a')).status).toBe(409);
    // an expired hold no longer counts
    await tdb.owner.query("update tenant_slug_history set changed_at = now() - interval '91 days' where old_slug = 'mr-1a'");
    await setSlug(a.accessToken, 'mr-5a').expect(200);
    // another tenant is not affected by a's holds
    const b = await signupTeacher(app, 'b@mail.com');
    await setSlug(b.accessToken, 'mr-b').expect(200);
    await setSlug(b.accessToken, 'mr-b2').expect(200);
  });

  it('a re-held slug moves to the latest owner and restarts the hold', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    await setSlug(a.accessToken, 'mr-a').expect(200);
    await setSlug(a.accessToken, 'mr-x').expect(200);
    await tdb.owner.query("update tenant_slug_history set changed_at = now() - interval '91 days'");
    await setSlug(b.accessToken, 'mr-a').expect(200);
    await setSlug(b.accessToken, 'mr-b').expect(200);
    expect(await history()).toEqual([{ old_slug: 'mr-a', owner_tenant_id: b.tenantId }]);
    expect((await setSlug(a.accessToken, 'mr-a')).status).toBe(409);
  });

  it('slug-available: invalid, reserved, taken, held, available', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    await setSlug(a.accessToken, 'mr-old').expect(200);
    await setSlug(a.accessToken, 'mr-live').expect(200);

    const cases: [string, boolean, string | null][] = [
      ['Admin', false, 'invalid'],
      ['a', false, 'invalid'],
      ['-ab', false, 'invalid'],
      ['x'.repeat(33), false, 'invalid'],
      ['dashboard', false, 'reserved'],
      ['admin', false, 'reserved'],
      ['web-api', false, 'reserved'],
      ['mr-live', false, 'taken'],
      ['mr-old', false, 'taken'],
      ['mr-fresh', true, null],
    ];
    for (const [slug, ok, reason] of cases) {
      const r = await available(slug);
      expect([slug, r.status, r.body]).toEqual([slug, 200, { slug, available: ok, reason }]);
    }

    // an expired hold is available again
    await tdb.owner.query("update tenant_slug_history set changed_at = now() - interval '91 days'");
    expect((await available('mr-old')).body).toEqual({ slug: 'mr-old', available: true, reason: null });

    // a missing or repeated parameter is invalid, never a 500
    const missing = await http().get('/public/slug-available');
    expect([missing.status, missing.body.available, missing.body.reason]).toEqual([200, false, 'invalid']);
    const repeated = await http().get('/public/slug-available?slug=ab-c&slug=de-f');
    expect([repeated.status, repeated.body.available, repeated.body.reason]).toEqual([200, false, 'invalid']);
  });

  it('slug-available is rate limited to 30 calls per minute per IP', async () => {
    for (let i = 0; i < 30; i++) expect((await available(`free-${i}`)).status).toBe(200);
    const r = await available('free-31');
    expect(r.status).toBe(429);
    expect(r.body.error.code).toBe('rate_limited');
  });
});
