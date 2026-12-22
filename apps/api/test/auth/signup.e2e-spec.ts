import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { TURNSTILE_VERIFIER } from '../../src/registrations/turnstile';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

describe('signup hardening: terms, slug at signup, Turnstile', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let tApp: INestApplication;
  let turnstileResult = true;
  const verifyCalls: { token: string; ip: string }[] = [];

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb, { trustProxy: 1 }));
    ({ app: tApp } = await createTestApp(tdb, {
      trustProxy: 1,
      env: { TURNSTILE_ENABLED: true, TURNSTILE_SECRET: 's' },
      overrides: [
        {
          token: TURNSTILE_VERIFIER,
          value: {
            verify: async (token: string, ip: string) => {
              verifyCalls.push({ token, ip });
              return turnstileResult;
            },
          },
        },
      ],
    }));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tApp?.close();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    turnstileResult = true;
    verifyCalls.length = 0;
  });

  let ipN = 0;
  const freshIp = () => `10.70.${Math.floor(++ipN / 250)}.${ipN % 250}`;
  const base = (email: string, extra: Record<string, unknown> = {}) => ({
    email,
    password: 'secret123',
    displayName: 'Sami',
    teacherName: 'Mr Sami',
    acceptTerms: true,
    ...extra,
  });
  const signup = (body: object, a: INestApplication = app) =>
    request(a.getHttpServer()).post('/auth/signup').set('X-Forwarded-For', freshIp()).send(body);
  const webSignup = (body: object, a: INestApplication = app, ip: string = freshIp()) =>
    request(a.getHttpServer()).post('/auth/web/signup').set('X-Forwarded-For', ip).set('x-mudarris-csrf', '1').send(body);
  const userExists = async (email: string) =>
    (await tdb.owner.query('select 1 from staff_users where email = $1', [email])).rowCount === 1;
  const counts = async () =>
    (
      await tdb.owner.query(
        'select (select count(*)::int from tenants) t, (select count(*)::int from staff_users) u, (select count(*)::int from memberships) m',
      )
    ).rows[0];

  it('requires acceptTerms: missing or false -> 400 validation_failed, nothing created', async () => {
    const noTerms: Record<string, unknown> = base('a@mail.com');
    delete noTerms.acceptTerms;
    const missing = await signup(noTerms);
    expect(missing.status).toBe(400);
    expect(missing.body.error.code).toBe('validation_failed');
    expect((await signup(base('a@mail.com', { acceptTerms: false }))).status).toBe(400);
    expect((await signup(base('a@mail.com', { acceptTerms: 'true' }))).status).toBe(400);
    expect(await counts()).toEqual({ t: 0, u: 0, m: 0 });
    expect((await signup(base('a@mail.com'))).status).toBe(201);
  });

  it('with slug: the new tenant gets it (GET /profile shows it)', async () => {
    const r = await signup(base('sami@mail.com', { slug: 'mr-sami' }));
    expect(r.status).toBe(201);
    const p = await request(app.getHttpServer()).get('/profile').set({ Authorization: `Bearer ${r.body.accessToken}` });
    expect(p.status).toBe(200);
    expect(p.body.slug).toBe('mr-sami');
    // a fresh signup records no slug history (there was no previous slug)
    expect((await tdb.owner.query('select count(*)::int n from tenant_slug_history')).rows[0].n).toBe(0);
  });

  it('without slug: the tenant has none', async () => {
    const r = await signup(base('sami@mail.com'));
    expect(r.status).toBe(201);
    const t = await tdb.owner.query('select slug from tenants where id = $1', [r.body.tenant.id]);
    expect(t.rows[0].slug).toBeNull();
  });

  it('a title typed into the teacher name becomes the honorific and never stays in the name', async () => {
    const profileOf = async (r: { body: { accessToken: string } }) =>
      (await request(app.getHttpServer()).get('/profile').set({ Authorization: `Bearer ${r.body.accessToken}` })).body;
    // base() signs up as "Mr Sami"
    const mr = await signup(base('mr@mail.com'));
    expect(mr.body.tenant.displayName).toBe('Sami');
    expect(await profileOf(mr)).toMatchObject({ displayName: 'Sami', honorific: 'mister', gender: 'male' });

    const miss = await signup(base('miss@mail.com', { teacherName: 'ميس منى' }));
    expect(await profileOf(miss)).toMatchObject({ displayName: 'منى', honorific: 'miss', gender: 'female' });

    // «أ.» is written by men and women alike: it is dropped and the default honorific stays
    const abbr = await signup(base('abbr@mail.com', { teacherName: 'أ. سامي عبد الله' }));
    expect(abbr.body.tenant.displayName).toBe('سامي عبد الله');
    expect(await profileOf(abbr)).toMatchObject({ displayName: 'سامي عبد الله', honorific: 'ustaz', gender: 'male' });

    const plain = await signup(base('plain@mail.com', { teacherName: 'مسعود علي' }));
    expect(await profileOf(plain)).toMatchObject({ displayName: 'مسعود علي', honorific: 'ustaz' });
  });

  it('a title chosen on the form is stored with its gender, and wins over one typed into the name', async () => {
    const profileOf = async (r: { body: { accessToken: string } }) =>
      (await request(app.getHttpServer()).get('/profile').set({ Authorization: `Bearer ${r.body.accessToken}` })).body;
    // the website's route
    const chosen = await webSignup(base('huda@mail.com', { teacherName: 'هدى سمير', honorific: 'miss' }));
    expect(chosen.status).toBe(201);
    expect(await profileOf(chosen)).toMatchObject({ displayName: 'هدى سمير', honorific: 'miss', gender: 'female' });

    // typed «مستر», chose «أستاذ»: the choice stands and the typed title still leaves the name
    const both = await webSignup(base('both@mail.com', { teacherName: 'مستر أحمد حسن', honorific: 'ustaz' }));
    expect(both.body.tenant.displayName).toBe('أحمد حسن');
    expect(await profileOf(both)).toMatchObject({ displayName: 'أحمد حسن', honorific: 'ustaz', gender: 'male' });

    // the in-app route takes it too
    const inApp = await signup(base('app@mail.com', { teacherName: 'منى', honorific: 'ustaza' }));
    expect(inApp.status).toBe(201);
    expect(await profileOf(inApp)).toMatchObject({ displayName: 'منى', honorific: 'ustaza', gender: 'female' });

    for (const send of [signup, webSignup]) {
      const bad = await send(base('bad@mail.com', { honorific: 'doctor' }));
      expect(bad.status).toBe(400);
      expect(bad.body.error.code).toBe('validation_failed');
    }
    expect(await userExists('bad@mail.com')).toBe(false);
  });

  it('direction overrides are dropped from the names; a name made only of them is empty', async () => {
    const r = await signup(base('rlo@mail.com', { teacherName: '\u202Eمنى\u202C عادل', displayName: '\u2067Mona\u2069' }));
    expect(r.status).toBe(201);
    expect(r.body.tenant.displayName).toBe('منى عادل');
    expect(r.body.user.displayName).toBe('Mona');
    const empty = await signup(base('empty@mail.com', { teacherName: '\u202E \u202C' }));
    expect(empty.status).toBe(400);
    expect(await userExists('empty@mail.com')).toBe(false);
  });

  it('a second signup with a taken slug -> 409 slug_taken, and nothing of it is created', async () => {
    expect((await signup(base('one@mail.com', { slug: 'mr-sami' }))).status).toBe(201);
    const before = await counts();
    const dup = await signup(base('two@mail.com', { slug: 'mr-sami' }));
    expect(dup.status).toBe(409);
    expect(dup.body.error.code).toBe('slug_taken');
    expect(await userExists('two@mail.com')).toBe(false);
    expect(await counts()).toEqual(before);
    // the email is still free afterwards
    expect((await signup(base('two@mail.com', { slug: 'mr-sami-2' }))).status).toBe(201);
  });

  it('a slug held by another tenant (renamed away < 90 days) -> 409, and the history row survives the rejected signup', async () => {
    const a = await signup(base('a@mail.com', { slug: 'mr-a' }));
    const auth = { Authorization: `Bearer ${a.body.accessToken}` };
    await request(app.getHttpServer()).put('/profile/slug').set(auth).send({ slug: 'mr-b' }).expect(200);
    const history = async () => (await tdb.owner.query('select old_slug, owner_tenant_id from tenant_slug_history')).rows;
    expect(await history()).toEqual([{ old_slug: 'mr-a', owner_tenant_id: a.body.tenant.id }]);

    const held = await signup(base('b@mail.com', { slug: 'mr-a' }));
    expect(held.status).toBe(409);
    expect(held.body.error.code).toBe('slug_taken');
    expect(await userExists('b@mail.com')).toBe(false);
    expect(await history()).toEqual([{ old_slug: 'mr-a', owner_tenant_id: a.body.tenant.id }]);

    // after the hold expires the slug is free at signup, and the stale row is consumed
    await tdb.owner.query("update tenant_slug_history set changed_at = now() - interval '91 days'");
    expect((await signup(base('b@mail.com', { slug: 'mr-a' }))).status).toBe(201);
    expect(await history()).toEqual([]);
  });

  it('rejects invalid and reserved slugs with 400 (same rule as PUT /profile/slug)', async () => {
    for (const slug of ['Mr-Sami', 'ab', '-sami', 'sami-', 'mr_sami', 'a'.repeat(33), 'admin', 'signup', 12]) {
      const r = await signup(base('a@mail.com', { slug }));
      expect([slug, r.status, r.body.error?.code]).toEqual([slug, 400, 'validation_failed']);
    }
    expect(await counts()).toEqual({ t: 0, u: 0, m: 0 });
  });

  it('rejects an over-long turnstileToken with 400 on the web route', async () => {
    expect((await webSignup(base('a@mail.com', { turnstileToken: 'x'.repeat(4097) }))).status).toBe(400);
  });

  it('Turnstile disabled: no token needed and the verifier is not called', async () => {
    expect((await signup(base('a@mail.com'))).status).toBe(201);
    expect(verifyCalls).toEqual([]);
  });

  it('Turnstile enabled: a failed or missing token -> 403 captcha_failed and no staff_users row', async () => {
    turnstileResult = false;
    const bad = await webSignup(base('a@mail.com', { turnstileToken: 'tok' }), tApp);
    expect(bad.status).toBe(403);
    expect(bad.body.error.code).toBe('captcha_failed');
    expect(verifyCalls).toEqual([{ token: 'tok', ip: expect.stringMatching(/^10\.70\./) }]);

    turnstileResult = true;
    const missing = await webSignup(base('a@mail.com'), tApp);
    expect(missing.status).toBe(403);
    expect(missing.body.error.code).toBe('captcha_failed');
    expect(verifyCalls).toHaveLength(1);

    expect(await userExists('a@mail.com')).toBe(false);
    expect(await counts()).toEqual({ t: 0, u: 0, m: 0 });
  });

  it('Turnstile enabled: a valid token signs up on the web route', async () => {
    const r = await webSignup(base('a@mail.com', { turnstileToken: 'good' }), tApp);
    expect(r.status).toBe(201);
    expect(await userExists('a@mail.com')).toBe(true);
  });

  it('Turnstile runs after the signup throttle: the 6th signup from one IP is 429 and never reaches the verifier', async () => {
    turnstileResult = false;
    const send = () =>
      webSignup(base('x@mail.com', { turnstileToken: 'tok' }), tApp, '10.99.0.1');
    for (let i = 0; i < 5; i++) expect((await send()).status).toBe(403);
    expect(verifyCalls).toHaveLength(5);
    expect((await send()).status).toBe(429);
    expect(verifyCalls).toHaveLength(5);
  });

  it('Ruling P5-SIGNUP: in-app /auth/signup needs no Turnstile even when enabled (still needs acceptTerms and the throttle)', async () => {
    turnstileResult = false;
    const r = await signup(base('app@mail.com'), tApp);
    expect(r.status).toBe(201);
    expect(verifyCalls).toEqual([]);
    expect((await signup(base('app2@mail.com', { acceptTerms: false }), tApp)).status).toBe(400);
    const send = () => request(tApp.getHttpServer()).post('/auth/signup').set('X-Forwarded-For', '10.99.0.2').send(base('y@mail.com', { acceptTerms: false }));
    for (let i = 0; i < 5; i++) expect((await send()).status).toBe(400);
    expect((await send()).status).toBe(429);
  });
});
