import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

const CSRF = { 'x-mudarris-csrf': '1' };
const WEB_ORIGIN = 'https://mudarris.online';

/** The Set-Cookie headers of a response, as an array. */
const setCookies = (r: request.Response): string[] => {
  const h = r.headers['set-cookie'] as unknown;
  return Array.isArray(h) ? (h as string[]) : typeof h === 'string' ? [h] : [];
};
/** The one `mdr_rt` Set-Cookie line (fails when there is none or several). */
const rtCookie = (r: request.Response): string => {
  const lines = setCookies(r).filter((c) => c.startsWith('mdr_rt='));
  expect(lines).toHaveLength(1);
  return lines[0];
};
/** The cookie value of a Set-Cookie `mdr_rt` line. */
const rtValue = (r: request.Response): string => rtCookie(r).split(';')[0].slice('mdr_rt='.length);

describe('web session cookie routes (/auth/web/*)', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let devApp: INestApplication;
  let redis: Redis;
  const prefixes: string[] = [];

  beforeAll(async () => {
    tdb = await createTestDb();
    redis = new Redis(loadEnv().REDIS_URL);
    let rateLimitPrefix: string;
    ({ app, rateLimitPrefix } = await createTestApp(tdb, { trustProxy: 1 }));
    prefixes.push(rateLimitPrefix);
    // A non-test, non-production app (as `pnpm dev`) with a dev origin allowed.
    ({ app: devApp, rateLimitPrefix } = await createTestApp(tdb, {
      trustProxy: 1,
      env: { NODE_ENV: 'development', WEB_DEV_ORIGINS: ['http://localhost:3001'] },
    }));
    prefixes.push(rateLimitPrefix);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await devApp?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    for (const prefix of prefixes) {
      const keys = await redis.keys(`${prefix}:*`);
      if (keys.length) await redis.del(...keys);
    }
  });

  // A fresh client IP per request keeps the per-IP throttles out of the way (each app has its own counters too).
  let ipN = 0;
  const freshIp = () => `10.81.${Math.floor(++ipN / 250)}.${ipN % 250}`;
  const http = (a: INestApplication = app) => request(a.getHttpServer());
  const post = (path: string, headers: Record<string, string> = CSRF, a: INestApplication = app) =>
    http(a).post(path).set('X-Forwarded-For', freshIp()).set(headers);
  const signupBody = (email: string) => ({
    email,
    password: 'secret123',
    displayName: 'Sami',
    teacherName: 'Mr Sami',
    acceptTerms: true,
  });
  const webSignup = (email = 'sami@mail.com') => post('/auth/web/signup').send(signupBody(email));
  const webLogin = (
    email = 'sami@mail.com',
    password = 'secret123',
    a: INestApplication = app,
    headers: Record<string, string> = CSRF,
  ) =>
    post('/auth/web/login', headers, a).send({ email, password });
  const webRefresh = (cookie?: string, headers: Record<string, string> = CSRF) => {
    const r = post('/auth/web/refresh', headers);
    return cookie === undefined ? r.send() : r.set('Cookie', `mdr_rt=${cookie}`).send();
  };
  const webLogout = (cookie?: string, headers: Record<string, string> = CSRF) => {
    const r = post('/auth/web/logout', headers);
    return cookie === undefined ? r.send() : r.set('Cookie', `mdr_rt=${cookie}`).send();
  };
  const me = (token: string) => http().get('/auth/me').set({ Authorization: `Bearer ${token}` });
  const expectCleared = (r: request.Response) => {
    const c = rtCookie(r);
    expect(c).toMatch(/^mdr_rt=;/);
    expect(c).toContain('Max-Age=0');
    expect(c).toContain('Path=/api/auth/web');
  };

  describe('login', () => {
    it('sets an HttpOnly, SameSite=Strict, path-scoped mdr_rt cookie; the body has no refresh token', async () => {
      expect((await webSignup()).status).toBe(201);
      const r = await webLogin();
      expect(r.status).toBe(200);
      const c = rtCookie(r);
      expect(c).toMatch(/^mdr_rt=[A-Za-z0-9_-]{43};/);
      expect(c).toContain('HttpOnly');
      expect(c).toContain('SameSite=Strict');
      expect(c).toContain('Path=/api/auth/web');
      expect(c).toContain('Max-Age=5184000');
      // NODE_ENV=test is the only case without Secure (plus the dev localhost rule below).
      expect(c).not.toContain('Secure');
      expect(r.body.refreshToken).toBeUndefined();
      expect(JSON.stringify(r.body)).not.toContain(rtValue(r));
      expect(r.body).toEqual({
        accessToken: expect.any(String),
        user: { id: expect.any(String), email: 'sami@mail.com', displayName: 'Sami' },
        tenant: { id: expect.any(String), displayName: 'Mr Sami' },
        mustChangePassword: false,
      });
      expect(r.headers['cache-control']).toBe('no-store');
      expect((await me(r.body.accessToken)).status).toBe(200);
      // The signup session has no device name; the login one is 'web'.
      const dev = await tdb.owner.query('select device_name from refresh_tokens where device_name is not null');
      expect(dev.rows).toEqual([{ device_name: 'web' }]);
    });

    it('wrong password -> 401 invalid_credentials and no cookie', async () => {
      await webSignup();
      const r = await webLogin('sami@mail.com', 'wrong-password');
      expect(r.status).toBe(401);
      expect(r.body.error.code).toBe('invalid_credentials');
      expect(setCookies(r).filter((c) => c.startsWith('mdr_rt='))).toHaveLength(0);
    });

    it('must_change_password: login says so; the access token then gets 403 must_change_password; refresh still works', async () => {
      await webSignup();
      await tdb.owner.query("update staff_users set must_change_password = true where email = 'sami@mail.com'");
      const r = await webLogin();
      expect(r.status).toBe(200);
      expect(r.body.mustChangePassword).toBe(true);
      const blocked = await http().get('/profile').set({ Authorization: `Bearer ${r.body.accessToken}` });
      expect(blocked.status).toBe(403);
      expect(blocked.body.error.code).toBe('must_change_password');
      expect((await webRefresh(rtValue(r))).status).toBe(200);
    });

    it('throttle: the 11th login in a minute from one IP -> 429', async () => {
      const headers = { ...CSRF, 'X-Forwarded-For': '10.99.0.1' };
      const statuses: number[] = [];
      for (let i = 0; i < 11; i++) {
        // One email per attempt, so the per-email limit (5) never fires first.
        const r = await http().post('/auth/web/login').set(headers).send({ email: `u${i}@mail.com`, password: 'x' });
        statuses.push(r.status);
      }
      expect(statuses.slice(0, 10).every((s) => s === 401)).toBe(true);
      expect(statuses[10]).toBe(429);
    });

    it('a CSRF-rejected login does not burn the login throttle', async () => {
      await webSignup();
      const headers = { 'X-Forwarded-For': '10.99.0.2' };
      for (let i = 0; i < 12; i++) {
        const r = await http().post('/auth/web/login').set(headers).send({ email: 'sami@mail.com', password: 'secret123' });
        expect(r.status).toBe(403);
      }
      const ok = await http()
        .post('/auth/web/login')
        .set({ ...headers, ...CSRF })
        .send({ email: 'sami@mail.com', password: 'secret123' });
      expect(ok.status).toBe(200);
    });

    it('invalid body -> 400 validation_failed', async () => {
      const r = await post('/auth/web/login').send({ email: 'not-an-email', password: 'x' });
      expect(r.status).toBe(400);
      expect(r.body.error.code).toBe('validation_failed');
    });
  });

  describe('signup', () => {
    it('201 with the cookie set and no refresh token in the body', async () => {
      const r = await webSignup();
      expect(r.status).toBe(201);
      expect(rtCookie(r)).toContain('HttpOnly');
      expect(r.body).toEqual({
        accessToken: expect.any(String),
        user: { id: expect.any(String), email: 'sami@mail.com', displayName: 'Sami' },
        tenant: { id: expect.any(String), displayName: 'Mr Sami' },
      });
      expect(r.headers['cache-control']).toBe('no-store');
      // The cookie from signup is a live session.
      expect((await webRefresh(rtValue(r))).status).toBe(200);
    });

    it('uses the Task 4 schema: acceptTerms is required', async () => {
      const body: Record<string, unknown> = signupBody('a@mail.com');
      delete body.acceptTerms;
      const r = await post('/auth/web/signup').send(body);
      expect(r.status).toBe(400);
      expect(r.body.error.code).toBe('validation_failed');
      expect(setCookies(r)).toHaveLength(0);
    });

    it('takes the page slug; a taken email -> 409 email_taken, no cookie', async () => {
      const r = await post('/auth/web/signup').send({ ...signupBody('a@mail.com'), slug: 'mr-sami' });
      expect(r.status).toBe(201);
      const t = await tdb.owner.query('select slug from tenants where id = $1', [r.body.tenant.id]);
      expect(t.rows[0].slug).toBe('mr-sami');
      const dup = await webSignup('a@mail.com');
      expect(dup.status).toBe(409);
      expect(dup.body.error.code).toBe('email_taken');
      expect(setCookies(dup)).toHaveLength(0);
    });
  });

  describe('refresh', () => {
    it('rotates: a new access token and a new cookie value; the old cookie -> 401 and a cleared cookie', async () => {
      const s = await webSignup();
      const old = rtValue(s);
      const r = await webRefresh(old);
      expect(r.status).toBe(200);
      expect(Object.keys(r.body)).toEqual(['accessToken']);
      expect((await me(r.body.accessToken)).status).toBe(200);
      const next = rtValue(r);
      expect(next).not.toBe(old);
      expect(rtCookie(r)).toContain('Max-Age=5184000');
      expect(r.headers['cache-control']).toBe('no-store');
      const replay = await webRefresh(old);
      expect(replay.status).toBe(401);
      expect(replay.body.error.code).toBe('unauthorized');
      expectCleared(replay);
      expect(JSON.stringify(replay.body)).not.toContain(old);
    });

    it('missing cookie -> 401 unauthorized and a cleared cookie', async () => {
      const r = await webRefresh();
      expect(r.status).toBe(401);
      expect(r.body.error.code).toBe('unauthorized');
      expectCleared(r);
    });

    it('unknown or oversized cookie -> 401 unauthorized and a cleared cookie', async () => {
      for (const v of ['nope', 'x'.repeat(5000)]) {
        const r = await webRefresh(v);
        expect(r.status).toBe(401);
        expect(r.body.error.code).toBe('unauthorized');
        expectCleared(r);
      }
    });

    it('ignores a refresh token sent in the body', async () => {
      const s = await webSignup();
      const r = await post('/auth/web/refresh').send({ refreshToken: rtValue(s) });
      expect(r.status).toBe(401);
    });

    it('reads mdr_rt among other cookies', async () => {
      const s = await webSignup();
      const r = await post('/auth/web/refresh').set('Cookie', `a=1; mdr_rt=${rtValue(s)}; theme=dark`).send();
      expect(r.status).toBe(200);
    });

    it('concurrent refreshes with one cookie (two tabs) all succeed with one successor; the family stays alive', async () => {
      const s = await webSignup();
      const old = rtValue(s);
      const rs = await Promise.all(Array.from({ length: 4 }, () => webRefresh(old)));
      expect(rs.map((r) => r.status)).toEqual([200, 200, 200, 200]);
      const values = new Set(rs.map(rtValue));
      expect(values.size).toBe(1);
      const [next] = [...values];
      expect(next).not.toBe(old);
      // Exactly one rotation happened, no reuse was detected, and the successor is live.
      const rows = await tdb.owner.query(
        'select count(*)::int n, count(*) filter (where revoked_at is not null)::int revoked from refresh_tokens',
      );
      expect(rows.rows[0]).toEqual({ n: 2, revoked: 0 });
      const reused = await tdb.owner.query("select count(*)::int n from audit_log where action = 'auth.token_reused'");
      expect(reused.rows[0].n).toBe(0);
      expect((await webRefresh(next)).status).toBe(200);
    });

    it('a stale cookie presented after the rotation finished is still reuse (401, family revoked)', async () => {
      const s = await webSignup();
      const old = rtValue(s);
      const r = await webRefresh(old);
      expect(r.status).toBe(200);
      expect((await webRefresh(old)).status).toBe(401);
      expect((await webRefresh(rtValue(r))).status).toBe(401);
    });
  });

  describe('logout', () => {
    it('revokes server-side, clears the cookie, 204; then refresh -> 401', async () => {
      const s = await webSignup();
      const v = rtValue(s);
      const out = await webLogout(v);
      expect(out.status).toBe(204);
      expectCleared(out);
      const live = await tdb.owner.query('select count(*)::int n from refresh_tokens where revoked_at is null');
      expect(live.rows[0].n).toBe(0);
      const r = await webRefresh(v);
      expect(r.status).toBe(401);
      expect(r.body.error.code).toBe('unauthorized');
    });

    it('is idempotent: twice, and without any cookie -> 204 and a cleared cookie', async () => {
      const s = await webSignup();
      expect((await webLogout(rtValue(s))).status).toBe(204);
      const again = await webLogout(rtValue(s));
      expect(again.status).toBe(204);
      expectCleared(again);
      const none = await webLogout();
      expect(none.status).toBe(204);
      expectCleared(none);
      expect((await webLogout('x'.repeat(5000))).status).toBe(204);
    });
  });

  describe('CSRF guard', () => {
    const routes = ['/auth/web/signup', '/auth/web/login', '/auth/web/refresh', '/auth/web/logout'];

    it('every route without x-mudarris-csrf -> 403 csrf_failed', async () => {
      for (const path of routes) {
        const r = await post(path, {}).send({});
        expect([path, r.status, r.body.error?.code]).toEqual([path, 403, 'csrf_failed']);
        expect(setCookies(r)).toHaveLength(0);
      }
    });

    it('a wrong header value -> 403 csrf_failed', async () => {
      for (const value of ['0', 'true', '11', '']) {
        const r = await post('/auth/web/refresh', { 'x-mudarris-csrf': value }).send();
        expect([value, r.status, r.body.error?.code]).toEqual([value, 403, 'csrf_failed']);
      }
    });

    it('a foreign Origin -> 403 csrf_failed on every route, even with the header', async () => {
      for (const origin of ['https://evil.example', 'null', 'https://mudarris.online.evil.example', 'http://mudarris.online']) {
        for (const path of routes) {
          const r = await post(path, { ...CSRF, Origin: origin }).send({});
          expect([origin, path, r.status, r.body.error?.code]).toEqual([origin, path, 403, 'csrf_failed']);
        }
      }
    });

    it('a cross-site logout cannot end the session', async () => {
      const s = await webSignup();
      const r = await post('/auth/web/logout', { Origin: 'https://evil.example' }).set('Cookie', `mdr_rt=${rtValue(s)}`).send();
      expect(r.status).toBe(403);
      expect((await webRefresh(rtValue(s))).status).toBe(200);
    });

    it('Origin equal to APP_WEB_URL passes; WEB_DEV_ORIGINS are refused unless configured', async () => {
      await webSignup();
      expect((await webLogin('sami@mail.com', 'secret123', app, { ...CSRF, Origin: WEB_ORIGIN })).status).toBe(200);
      const dev = await webLogin('sami@mail.com', 'secret123', app, { ...CSRF, Origin: 'http://localhost:3001' });
      expect(dev.status).toBe(403);
    });
  });

  describe('Secure flag outside NODE_ENV=test (dev app)', () => {
    it('Secure unless the request comes from an http://localhost origin; dev origins pass CSRF there', async () => {
      await webSignup();
      const local = await webLogin('sami@mail.com', 'secret123', devApp, { ...CSRF, Origin: 'http://localhost:3001' });
      expect(local.status).toBe(200);
      expect(rtCookie(local)).not.toContain('Secure');
      const site = await webLogin('sami@mail.com', 'secret123', devApp, { ...CSRF, Origin: WEB_ORIGIN });
      expect(site.status).toBe(200);
      expect(rtCookie(site)).toMatch(/; Secure(;|$)/);
      const noOrigin = await webLogin('sami@mail.com', 'secret123', devApp);
      expect(noOrigin.status).toBe(200);
      expect(rtCookie(noOrigin)).toMatch(/; Secure(;|$)/);
    });
  });
});
