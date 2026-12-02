import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { sign } from 'jsonwebtoken';
import request from 'supertest';
import { base32Decode, totpAt, TOTP_PERIOD_SECONDS } from '../../src/admin/totp';
import { runCreateAdmin } from '../../src/admin/create-admin';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

const CSRF = { 'x-mudarris-csrf': '1' };
const PASSWORD = 'correct horse battery staple';
const EMAIL = 'root@mudarris.online';
const TWELVE_HOURS_MS = 12 * 60 * 60 * 1000;

const setCookies = (r: request.Response): string[] => {
  const h = r.headers['set-cookie'] as unknown;
  return Array.isArray(h) ? (h as string[]) : typeof h === 'string' ? [h] : [];
};
const adminCookie = (r: request.Response): string => {
  const lines = setCookies(r).filter((c) => c.startsWith('mdr_admin_rt='));
  expect(lines).toHaveLength(1);
  return lines[0];
};
const cookieValue = (r: request.Response) => adminCookie(r).split(';')[0].slice('mdr_admin_rt='.length);

describe('platform admin auth (/admin/auth/*) and create-admin', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let now = Date.UTC(2027, 0, 10, 9, 0, 5);

  beforeAll(async () => {
    tdb = await createTestDb();
    redis = new Redis(loadEnv().REDIS_URL);
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, {
      trustProxy: 1,
      overrides: [{ token: CLOCK, value: () => now }],
    }));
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
    // Each test starts on a fresh 30 s step, far from the previous test's.
    now += 10 * 60 * 1000;
  });

  let ipN = 0;
  const freshIp = () => `10.91.${Math.floor(++ipN / 250)}.${ipN % 250}`;
  const post = (path: string, ip = freshIp()) =>
    request(app.getHttpServer()).post(path).set('X-Forwarded-For', ip).set(CSRF);

  /** Runs the CLI entry point against the test database, capturing its output. */
  /** `password: null` = ADMIN_PASSWORD unset. */
  const cli = async (args: string[], password: string | null = PASSWORD) => {
    const out: string[] = [];
    const err: string[] = [];
    const code = await runCreateAdmin(
      args,
      { DATABASE_URL: tdb.appUrl, CODE_ENC_KEY: loadEnv().CODE_ENC_KEY, ADMIN_PASSWORD: password ?? undefined },
      { out: (l) => out.push(l), err: (l) => err.push(l) },
    );
    return { code, out, err };
  };

  /** Creates an admin through the CLI and returns its decoded TOTP secret. */
  const createAdmin = async (email = EMAIL) => {
    const r = await cli([email]);
    expect(r.code).toBe(0);
    const secret = new URL(r.out[1]).searchParams.get('secret');
    return base32Decode(secret!);
  };
  const step = () => Math.floor(now / 1000 / TOTP_PERIOD_SECONDS);
  const login = (body: Record<string, unknown>, ip?: string) => post('/admin/auth/login', ip).send(body);

  describe('create-admin CLI', () => {
    it('prints exactly "created <email>" and the otpauth URI, never the password', async () => {
      const r = await cli(['Boss@Mudarris.online']);
      expect(r.code).toBe(0);
      expect(r.out).toHaveLength(2);
      expect(r.out[0]).toBe('created Boss@Mudarris.online');
      expect(r.out[1]).toMatch(
        /^otpauth:\/\/totp\/Mudarris:Boss@Mudarris\.online\?secret=[A-Z2-7]{32}&issuer=Mudarris&algorithm=SHA1&digits=6&period=30$/,
      );
      expect([...r.out, ...r.err].join('\n')).not.toContain(PASSWORD);

      const { rows } = await tdb.owner.query(
        'select email, password_hash, totp_secret_enc, totp_last_step, status from platform_admins',
      );
      expect(rows).toHaveLength(1);
      const row = rows[0];
      expect(row.status).toBe('active');
      expect(Number(row.totp_last_step)).toBe(0);
      expect(row.password_hash).toMatch(/^\$argon2id\$/);
      const secretB32 = new URL(r.out[1]).searchParams.get('secret')!;
      const raw = base32Decode(secretB32);
      const blob = row.totp_secret_enc as Buffer;
      expect(blob.includes(raw)).toBe(false);
      expect(blob.toString('latin1')).not.toContain(secretB32);
    });

    it('exits 1 when the email already exists (case-insensitive) and prints no URI', async () => {
      await createAdmin('root@mudarris.online');
      const r = await cli(['ROOT@mudarris.online']);
      expect(r.code).toBe(1);
      expect(r.out).toEqual([]);
      const { rows } = await tdb.owner.query('select count(*)::int as n from platform_admins');
      expect(rows[0].n).toBe(1);
    });

    it('exits 1 without ADMIN_PASSWORD, with one under 14 chars, or without a valid email', async () => {
      for (const [args, pw] of [
        [[EMAIL], null],
        [[EMAIL], 'thirteen-char'],
        [[], PASSWORD],
        [['not-an-email'], PASSWORD],
        [[EMAIL, 'extra'], PASSWORD],
      ] as [string[], string | null][]) {
        const r = await cli(args, pw);
        expect(r.code).toBe(1);
        expect(r.out).toEqual([]);
        if (pw) expect(r.err.join('\n')).not.toContain(pw);
      }
      const { rows } = await tdb.owner.query('select count(*)::int as n from platform_admins');
      expect(rows[0].n).toBe(0);
    });
  });

  describe('login', () => {
    it('password + TOTP -> 200 {accessToken, admin}, the admin cookie and an admin.login audit', async () => {
      const secret = await createAdmin();
      const r = await login({ email: EMAIL, password: PASSWORD, totp: totpAt(secret, step()) }).expect(200);
      expect(r.body).toEqual({ accessToken: expect.any(String), admin: { id: expect.any(String), email: EMAIL } });
      expect(r.headers['cache-control']).toBe('no-store');
      const c = adminCookie(r);
      expect(c).toMatch(/^mdr_admin_rt=[A-Za-z0-9_-]{43}; Max-Age=43200; Path=\/api\/admin\/auth; HttpOnly; SameSite=Strict$/);
      expect(JSON.stringify(r.body)).not.toContain(cookieValue(r));

      const { rows: sessions } = await tdb.owner.query(
        'select admin_id, created_at, absolute_expires_at, revoked_at from platform_admin_sessions',
      );
      expect(sessions).toHaveLength(1);
      expect(sessions[0].admin_id).toBe(r.body.admin.id);
      expect(sessions[0].absolute_expires_at.getTime()).toBe(now + TWELVE_HOURS_MS);
      expect(sessions[0].revoked_at).toBeNull();

      const { rows: audit } = await tdb.owner.query(
        `select tenant_id, actor_type, actor_id, action, entity, entity_id, data from audit_log where action like 'admin.%'`,
      );
      expect(audit).toEqual([
        {
          tenant_id: null,
          actor_type: 'admin',
          actor_id: r.body.admin.id,
          action: 'admin.login',
          entity: 'platform_admin',
          entity_id: r.body.admin.id,
          data: {},
        },
      ]);
    });

    it('the admin access token is HS256 with {sub, typ:"admin"} and a 600 s TTL', async () => {
      const secret = await createAdmin();
      const r = await login({ email: EMAIL, password: PASSWORD, totp: totpAt(secret, step()) }).expect(200);
      const [h, p] = (r.body.accessToken as string).split('.').slice(0, 2).map((s) => JSON.parse(Buffer.from(s, 'base64url').toString()));
      expect(h.alg).toBe('HS256');
      expect(p.sub).toBe(r.body.admin.id);
      expect(p.typ).toBe('admin');
      expect(p.exp - p.iat).toBe(600);
      const { rows } = await tdb.owner.query('select id from platform_admin_sessions');
      expect(p.sid).toBe(rows[0].id);
    });

    it('wrong TOTP, wrong password and unknown email give identical 401 bodies', async () => {
      const secret = await createAdmin();
      const code = totpAt(secret, step());
      const wrongCode = code === '000000' ? '000001' : '000000';
      const bodies = [];
      for (const body of [
        { email: EMAIL, password: PASSWORD, totp: wrongCode },
        { email: EMAIL, password: `${PASSWORD}x`, totp: code },
        { email: 'nobody@mudarris.online', password: PASSWORD, totp: code },
        { email: EMAIL, password: PASSWORD, totp: 'abc' },
      ]) {
        const r = await login(body).expect(401);
        expect(setCookies(r)).toEqual([]);
        bodies.push(r.body);
      }
      expect(bodies[0]).toEqual({ error: { code: 'invalid_credentials', message: expect.any(String) } });
      for (const b of bodies) expect(b).toEqual(bodies[0]);
      const { rows } = await tdb.owner.query('select count(*)::int as n from platform_admin_sessions');
      expect(rows[0].n).toBe(0);
    });

    it('a wrong TOTP after a wrong-password attempt does not burn the step (only success records it)', async () => {
      const secret = await createAdmin();
      const code = totpAt(secret, step());
      await login({ email: EMAIL, password: 'wrong password!!', totp: code }).expect(401);
      await login({ email: EMAIL, password: PASSWORD, totp: code }).expect(200);
    });

    it('reusing the same TOTP code for a second login is 401 (replay), a later step works', async () => {
      const secret = await createAdmin();
      const code = totpAt(secret, step());
      await login({ email: EMAIL, password: PASSWORD, totp: code }).expect(200);
      const again = await login({ email: EMAIL, password: PASSWORD, totp: code }).expect(401);
      expect(again.body.error.code).toBe('invalid_credentials');
      // An older step (still inside the drift window) is refused too.
      await login({ email: EMAIL, password: PASSWORD, totp: totpAt(secret, step() - 1) }).expect(401);
      now += TOTP_PERIOD_SECONDS * 1000;
      await login({ email: EMAIL, password: PASSWORD, totp: totpAt(secret, step()) }).expect(200);
    });

    it('two concurrent logins with the same code: exactly one wins', async () => {
      const secret = await createAdmin();
      const code = totpAt(secret, step());
      const rs = await Promise.all([1, 2, 3].map(() => login({ email: EMAIL, password: PASSWORD, totp: code })));
      expect(rs.map((r) => r.status).sort()).toEqual([200, 401, 401]);
      const { rows } = await tdb.owner.query(`select count(*)::int as n from audit_log where action = 'admin.login_failed'`);
      expect(rows[0].n).toBe(2);
    });

    it('M2: losing the TOTP step race (verified, then the conditional UPDATE finds the step used) is 401 + admin.login_failed', async () => {
      const secret = await createAdmin();
      const code = totpAt(secret, step());
      // Hold a row lock that sets the step: the login reads the committed (old) step, verifies the code,
      // then blocks on its conditional UPDATE, which re-checks after our commit and matches no row.
      const holder = await tdb.owner.connect();
      try {
        await holder.query('begin');
        await holder.query('update platform_admins set totp_last_step = $1', [step()]);
        const pending = login({ email: EMAIL, password: PASSWORD, totp: code });
        const done = pending.then((r) => r);
        for (let i = 0; i < 200; i++) {
          const { rows } = await tdb.owner.query(
            `select count(*)::int as n from pg_stat_activity where datname = current_database() and wait_event_type = 'Lock'`,
          );
          if (rows[0].n > 0) break;
          await new Promise((res) => setTimeout(res, 25));
        }
        await holder.query('commit');
        const r = await done;
        expect(r.status).toBe(401);
        expect(r.body.error.code).toBe('invalid_credentials');
      } finally {
        holder.release();
      }
      const { rows } = await tdb.owner.query(`select action from audit_log where action like 'admin.%' order by at`);
      expect(rows.map((x) => x.action)).toEqual(['admin.login_failed']);
      const sessions = await tdb.owner.query('select count(*)::int as n from platform_admin_sessions');
      expect(sessions.rows[0].n).toBe(0);
    });

    it('M1: an undecryptable TOTP secret (rotated key, corrupt row) is the same 401 + admin.login_failed, not a 500', async () => {
      const secret = await createAdmin();
      await tdb.owner.query(`update platform_admins set totp_secret_enc = '\\x00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff'`);
      const r = await login({ email: EMAIL, password: PASSWORD, totp: totpAt(secret, step()) }).expect(401);
      expect(r.body).toEqual({ error: { code: 'invalid_credentials', message: expect.any(String) } });
      const { rows } = await tdb.owner.query(`select action, data from audit_log where action like 'admin.%'`);
      expect(rows).toEqual([{ action: 'admin.login_failed', data: { email: EMAIL } }]);
    });

    it('A-M6: the email in the admin.login_failed audit row is truncated to 64 chars', async () => {
      const long = `${'a'.repeat(200)}@mail.com`;
      await login({ email: long, password: PASSWORD, totp: '000000' }).expect(401);
      const { rows } = await tdb.owner.query(`select data from audit_log where action = 'admin.login_failed'`);
      expect(rows[0].data.email).toBe('a'.repeat(64));
    });

    it('a disabled admin cannot log in (same 401)', async () => {
      const secret = await createAdmin();
      await tdb.owner.query(`update platform_admins set status = 'disabled'`);
      const r = await login({ email: EMAIL, password: PASSWORD, totp: totpAt(secret, step()) }).expect(401);
      expect(r.body.error.code).toBe('invalid_credentials');
    });

    it('requires the CSRF header', async () => {
      const secret = await createAdmin();
      await request(app.getHttpServer())
        .post('/admin/auth/login')
        .send({ email: EMAIL, password: PASSWORD, totp: totpAt(secret, step()) })
        .expect(403);
    });

    it('throttles 5 attempts per 10 min per email (6th is 429 even from new IPs)', async () => {
      await createAdmin();
      for (let i = 0; i < 5; i++) await login({ email: EMAIL, password: 'nope-nope-nope', totp: '000000' }).expect(401);
      await login({ email: ' Root@Mudarris.online ', password: 'nope-nope-nope', totp: '000000' }).expect(429);
    });

    it('throttles 5 attempts per 10 min per IP (6th is 429 with a new email)', async () => {
      const ip = '10.92.0.1';
      for (let i = 0; i < 5; i++) await login({ email: `x${i}@m.online`, password: 'nope-nope-nope', totp: '000000' }, ip).expect(401);
      await login({ email: 'y@m.online', password: 'nope-nope-nope', totp: '000000' }, ip).expect(429);
    });
  });

  describe('token separation', () => {
    it('an admin access token is 401 on a staff route (GET /profile)', async () => {
      const secret = await createAdmin();
      const r = await login({ email: EMAIL, password: PASSWORD, totp: totpAt(secret, step()) }).expect(200);
      await request(app.getHttpServer()).get('/profile').set('Authorization', `Bearer ${r.body.accessToken}`).expect(401);
    });

    it('the staff guard rejects any token carrying typ, even one signed with JWT_SECRET', async () => {
      const forged = sign(
        { sub: '0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b', tid: '0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5c', role: 'owner', perms: [], typ: 'admin' },
        loadEnv().JWT_SECRET,
        { algorithm: 'HS256', expiresIn: 600 },
      );
      const r = await request(app.getHttpServer()).get('/profile').set('Authorization', `Bearer ${forged}`).expect(401);
      expect(r.body.error.code).toBe('unauthorized');
    });
  });

  describe('refresh and logout', () => {
    const loginOk = async () => {
      const secret = await createAdmin();
      return login({ email: EMAIL, password: PASSWORD, totp: totpAt(secret, step()) }).expect(200);
    };
    const refresh = (cookie?: string) => {
      const r = post('/admin/auth/refresh');
      return cookie ? r.set('Cookie', `mdr_admin_rt=${cookie}`) : r;
    };

    it('rotates the cookie and returns a new access token; the old cookie is then 401', async () => {
      const l = await loginOk();
      const old = cookieValue(l);
      now += 60 * 60 * 1000;
      const r = await refresh(old).expect(200);
      expect(r.body).toEqual({ accessToken: expect.any(String) });
      const next = cookieValue(r);
      expect(next).not.toBe(old);
      // Max-Age counts down to the absolute expiry, never past it.
      expect(adminCookie(r)).toContain(`Max-Age=${(TWELVE_HOURS_MS - 60 * 60 * 1000) / 1000};`);
      const next2 = cookieValue(await refresh(next).expect(200));
      // Two rotations back is no longer prev_token_hash: a plain 401, the session stays live.
      await refresh(old).expect(401);
      await refresh(next2).expect(200);
    });

    it('refresh at or after absolute_expires_at is 401 and clears the cookie', async () => {
      const l = await loginOk();
      const c = cookieValue(l);
      now += TWELVE_HOURS_MS;
      const r = await refresh(c).expect(401);
      expect(adminCookie(r)).toMatch(/^mdr_admin_rt=; Max-Age=0; Path=\/api\/admin\/auth; HttpOnly; SameSite=Strict$/);
    });

    it('refresh without a cookie, with a staff cookie name, or with garbage is 401', async () => {
      await refresh().expect(401);
      await post('/admin/auth/refresh').set('Cookie', 'mdr_rt=abc').expect(401);
      await refresh('x'.repeat(43)).expect(401);
    });

    it('refresh is 401 once the admin is disabled', async () => {
      const l = await loginOk();
      await tdb.owner.query(`update platform_admins set status = 'disabled'`);
      await refresh(cookieValue(l)).expect(401);
    });

    it('logout -> 204, clears the cookie and revokes the session; idempotent', async () => {
      const l = await loginOk();
      const c = cookieValue(l);
      const r = await post('/admin/auth/logout').set('Cookie', `mdr_admin_rt=${c}`).expect(204);
      expect(adminCookie(r)).toContain('Max-Age=0');
      const { rows } = await tdb.owner.query('select revoked_at from platform_admin_sessions');
      expect(rows[0].revoked_at).not.toBeNull();
      await refresh(c).expect(401);
      await post('/admin/auth/logout').set('Cookie', `mdr_admin_rt=${c}`).expect(204);
      await post('/admin/auth/logout').expect(204);
    });

    const stats = (token: string) => request(app.getHttpServer()).get('/admin/stats').set('Authorization', `Bearer ${token}`);

    it('logout revokes the sid: the access token of that session is 401 at once', async () => {
      const l = await loginOk();
      await stats(l.body.accessToken).expect(200);
      await post('/admin/auth/logout').set('Cookie', `mdr_admin_rt=${cookieValue(l)}`).expect(204);
      await stats(l.body.accessToken).expect(401);
    });

    it('an access token is only good for its own live session (other sessions unaffected)', async () => {
      const secret = await createAdmin();
      const a = await login({ email: EMAIL, password: PASSWORD, totp: totpAt(secret, step()) }).expect(200);
      now += TOTP_PERIOD_SECONDS * 1000;
      const b = await login({ email: EMAIL, password: PASSWORD, totp: totpAt(secret, step()) }).expect(200);
      await post('/admin/auth/logout').set('Cookie', `mdr_admin_rt=${cookieValue(a)}`).expect(204);
      await stats(a.body.accessToken).expect(401);
      await stats(b.body.accessToken).expect(200);
      // Past the session's absolute expiry the access token is dead too, whatever its own exp says.
      now += TWELVE_HOURS_MS;
      await stats(b.body.accessToken).expect(401);
    });

    it('reuse detection: a stolen cookie rotated by the attacker, then the stale legit cookie revokes the session', async () => {
      const l = await loginOk();
      const stolen = cookieValue(l);
      // The attacker refreshes first and now holds the live cookie.
      const atk = await refresh(stolen).expect(200);
      const attackerCookie = cookieValue(atk);
      await stats(atk.body.accessToken).expect(200);
      // The legitimate browser presents its (now rotated-out) cookie: reuse -> 401, session revoked.
      const legit = await refresh(stolen).expect(401);
      expect(adminCookie(legit)).toContain('Max-Age=0');
      const { rows } = await tdb.owner.query('select revoked_at from platform_admin_sessions');
      expect(rows[0].revoked_at).not.toBeNull();
      const audit = await tdb.owner.query(
        `select actor_type, actor_id, action, entity, entity_id, data from audit_log where action = 'admin.token_reused'`,
      );
      expect(audit.rows).toEqual([
        { actor_type: 'admin', actor_id: l.body.admin.id, action: 'admin.token_reused', entity: 'platform_admin_session', entity_id: expect.any(String), data: {} },
      ]);
      // The attacker's cookie and access token are both dead now.
      await refresh(attackerCookie).expect(401);
      await stats(atk.body.accessToken).expect(401);
    });

    it('concurrent refreshes of one cookie (two tabs) share one rotation instead of tripping reuse', async () => {
      const l = await loginOk();
      const c = cookieValue(l);
      const rs = await Promise.all([refresh(c), refresh(c)]);
      expect(rs.map((r) => r.status)).toEqual([200, 200]);
      expect(cookieValue(rs[0])).toBe(cookieValue(rs[1]));
      const { rows } = await tdb.owner.query('select revoked_at from platform_admin_sessions');
      expect(rows[0].revoked_at).toBeNull();
    });
  });
});
