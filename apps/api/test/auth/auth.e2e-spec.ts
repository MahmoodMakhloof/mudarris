import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { sign } from 'jsonwebtoken';
import { emailKey } from '../../src/auth/login-throttle.guard';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { Permission } from '../../src/permissions/permission.enum';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

const ALL = [
  'view_students', 'edit_students', 'delete_students', 'view_groups', 'edit_groups',
  'view_invoices', 'edit_invoices', 'collect_payments', 'view_payments', 'view_exams',
  'create_exams', 'run_exams', 'view_results', 'grade_exams', 'mark_attendance',
  'view_attendance', 'mark_homework', 'view_homework', 'send_whatsapp', 'view_reports',
  'manage_employees', 'manage_settings', 'manage_backup', 'manage_access_codes',
];

describe('staff auth', () => {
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
  const signup = (email = 'ahmed@mail.com', password = 'secret123') =>
    http().post('/auth/signup').send({ email, password, displayName: 'Ahmed', teacherName: 'Mr Ahmed' , acceptTerms: true });
  const login = (email: string, password: string) =>
    http().post('/auth/login').send({ email, password, deviceName: 'test' });

  it('permission enum matches the agreed list', () => {
    expect(Object.values(Permission).sort()).toEqual([...ALL].sort());
  });

  it('signup creates tenant (trial), user and owner membership with every permission', async () => {
    const res = await signup();
    expect(res.status).toBe(201);
    expect(res.body.accessToken).toEqual(expect.any(String));
    expect(res.body.refreshToken).toEqual(expect.any(String));
    expect(res.body.user).toEqual({ id: expect.any(String), email: 'ahmed@mail.com', displayName: 'Ahmed' });
    expect(res.body.tenant).toEqual({ id: expect.any(String), displayName: 'Ahmed' }); // the typed title became the honorific
    const t = await tdb.owner.query('select status from tenants where id=$1', [res.body.tenant.id]);
    expect(t.rows[0].status).toBe('trial');
    const m = await tdb.owner.query('select role, permissions from memberships where user_id=$1', [res.body.user.id]);
    expect(m.rows[0].role).toBe('owner');
    expect([...m.rows[0].permissions].sort()).toEqual([...ALL].sort());
    const me = await http().get('/auth/me').set('Authorization', `Bearer ${res.body.accessToken}`);
    expect(me.status).toBe(200);
    expect(me.body).toMatchObject({ sub: res.body.user.id, tid: res.body.tenant.id, role: 'owner' });
  });

  it('rejects invalid signup payloads with validation_failed', async () => {
    const res = await signup('ahmed@mail.com', 'short');
    expect(res.status).toBe(400);
    expect(res.body.error.code).toBe('validation_failed');
  });

  it('email variants: 409 email_taken and login with either form works', async () => {
    await signup('ahmed@mail.com');
    const dup = await signup('Ahmed@Mail.com ');
    expect(dup.status).toBe(409);
    expect(dup.body).toEqual({ error: { code: 'email_taken', message: expect.any(String) } });
    expect((await login('AHMED@mail.com', 'secret123')).status).toBe(200);
    expect((await login(' ahmed@mail.com', 'secret123')).status).toBe(200);
  });

  it('login returns tokens + mustChangePassword; wrong password and unknown email give identical 401', async () => {
    await signup();
    const ok = await login('ahmed@mail.com', 'secret123');
    expect(ok.status).toBe(200);
    expect(ok.body.mustChangePassword).toBe(false);
    expect(ok.body.tenant.displayName).toBe('Ahmed');
    const bad = await login('ahmed@mail.com', 'wrongpass1');
    const unknown = await login('nobody@mail.com', 'secret123');
    expect(bad.status).toBe(401);
    expect(unknown.status).toBe(401);
    expect(bad.body).toEqual(unknown.body);
    expect(bad.body.error.code).toBe('invalid_credentials');
  });

  it('refresh rotates; the old token then fails as reused', async () => {
    const s = await signup();
    const r1 = s.body.refreshToken;
    const rot = await http().post('/auth/refresh').send({ refreshToken: r1 });
    expect(rot.status).toBe(200);
    expect(rot.body.accessToken).toEqual(expect.any(String));
    expect(rot.body.refreshToken).not.toBe(r1);
  });

  it('refresh replay: R1 -> R2; R1 again -> token_reused; R2 then dead', async () => {
    const s = await signup();
    const r1 = s.body.refreshToken;
    const r2 = (await http().post('/auth/refresh').send({ refreshToken: r1 })).body.refreshToken;
    const replay = await http().post('/auth/refresh').send({ refreshToken: r1 });
    expect(replay.status).toBe(401);
    expect(replay.body.error.code).toBe('token_reused');
    const dead = await http().post('/auth/refresh').send({ refreshToken: r2 });
    expect(dead.status).toBe(401);
    const rows = await tdb.owner.query('select revoked_at from refresh_tokens');
    expect(rows.rows.every((r) => r.revoked_at)).toBe(true);
  });

  it('concurrent use of one refresh token yields exactly one successor', async () => {
    const s = await signup();
    const rs = await Promise.all(
      Array.from({ length: 4 }, () => http().post('/auth/refresh').send({ refreshToken: s.body.refreshToken })),
    );
    expect(rs.filter((r) => r.status === 200)).toHaveLength(1);
    const alive = await tdb.owner.query(
      'select count(*)::int n from refresh_tokens where revoked_at is null and rotated_at is null',
    );
    expect(alive.rows[0].n).toBe(0); // loser detected reuse and revoked the family
  });

  it('unknown / expired refresh token -> 401 invalid_token', async () => {
    const unknown = await http().post('/auth/refresh').send({ refreshToken: 'nope' });
    expect(unknown.status).toBe(401);
    expect(unknown.body.error.code).toBe('invalid_token');
    const s = await signup();
    await tdb.owner.query("update refresh_tokens set expires_at = now() - interval '1 minute'");
    const expired = await http().post('/auth/refresh').send({ refreshToken: s.body.refreshToken });
    expect(expired.body.error.code).toBe('invalid_token');
  });

  it('logout revokes the family and returns 204', async () => {
    const s = await signup();
    const out = await http().post('/auth/logout').send({ refreshToken: s.body.refreshToken });
    expect(out.status).toBe(204);
    const res = await http().post('/auth/refresh').send({ refreshToken: s.body.refreshToken });
    expect(res.status).toBe(401);
  });

  it('a JWT whose tid is not the user\'s membership tenant -> 401 (no cross-tenant role reuse)', async () => {
    const a = await signup('a@mail.com');
    const b = await signup('b@mail.com');
    const forged = sign(
      { sub: a.body.user.id, tid: b.body.tenant.id, role: 'owner', perms: [] },
      loadEnv().JWT_SECRET,
      { algorithm: 'HS256', expiresIn: 60 },
    );
    const res = await http().get('/auth/me').set('Authorization', `Bearer ${forged}`);
    expect(res.status).toBe(401);
    expect(res.body.error.code).toBe('unauthorized');
    const students = await http().get('/students').set('Authorization', `Bearer ${forged}`);
    expect(students.status).toBe(401);
  });

  it('missing access token -> 401 unauthorized', async () => {
    const res = await http().get('/auth/me');
    expect(res.status).toBe(401);
    expect(res.body.error.code).toBe('unauthorized');
  });

  it('change-password clears the flag, revokes other families, and the new password works', async () => {
    const s = await signup();
    const other = await login('ahmed@mail.com', 'secret123'); // second family
    await tdb.owner.query('update staff_users set must_change_password = true');
    const blocked = await http().get('/auth/me').set('Authorization', `Bearer ${s.body.accessToken}`);
    expect(blocked.status).toBe(403);
    expect(blocked.body.error.code).toBe('must_change_password');

    const bad = await http()
      .post('/auth/change-password')
      .set('Authorization', `Bearer ${s.body.accessToken}`)
      .send({ currentPassword: 'wrong-wrong', newPassword: 'brandnew123', refreshToken: s.body.refreshToken });
    expect(bad.status).toBe(400);
    expect(bad.body.error.code).toBe('wrong_password');

    const missing = await http()
      .post('/auth/change-password')
      .set('Authorization', `Bearer ${s.body.accessToken}`)
      .send({ currentPassword: 'secret123', newPassword: 'brandnew123' });
    expect(missing.status).toBe(400);
    expect(missing.body.error.code).toBe('validation_failed');

    const foreign = await http()
      .post('/auth/change-password')
      .set('Authorization', `Bearer ${s.body.accessToken}`)
      .send({ currentPassword: 'secret123', newPassword: 'brandnew123', refreshToken: 'not-mine' });
    expect(foreign.status).toBe(401);
    expect(foreign.body.error.code).toBe('invalid_token');

    const ok = await http()
      .post('/auth/change-password')
      .set('Authorization', `Bearer ${s.body.accessToken}`)
      .send({ currentPassword: 'secret123', newPassword: 'brandnew123', refreshToken: s.body.refreshToken });
    expect(ok.status).toBe(204);
    expect((await http().get('/auth/me').set('Authorization', `Bearer ${s.body.accessToken}`)).status).toBe(200);
    expect((await login('ahmed@mail.com', 'secret123')).status).toBe(401);
    const relog = await login('ahmed@mail.com', 'brandnew123');
    expect(relog.status).toBe(200);
    expect(relog.body.mustChangePassword).toBe(false);
    // other family revoked; the caller's own family (s) survives
    expect((await http().post('/auth/refresh').send({ refreshToken: other.body.refreshToken })).status).toBe(401);
    expect((await http().post('/auth/refresh').send({ refreshToken: s.body.refreshToken })).status).toBe(200);
  });

  it('change-password checks the refresh token before the password (no password oracle)', async () => {
    const s = await signup();
    const auth = { Authorization: `Bearer ${s.body.accessToken}` };
    const cp = (currentPassword: string, refreshToken: string) =>
      http().post('/auth/change-password').set(auth).send({ currentPassword, newPassword: 'brandnew123', refreshToken });
    const wrongBoth = await cp('wrong-wrong', 'not-mine');
    const rightPw = await cp('secret123', 'not-mine');
    expect(wrongBoth.status).toBe(401);
    expect(wrongBoth.body).toEqual(rightPw.body);
    expect(wrongBoth.body.error.code).toBe('invalid_token');
    // A rotated (or revoked) token of the caller is not a valid "keep" token either.
    const next = (await http().post('/auth/refresh').send({ refreshToken: s.body.refreshToken })).body.refreshToken;
    const rotated = await cp('secret123', s.body.refreshToken);
    expect(rotated.status).toBe(401);
    expect(rotated.body.error.code).toBe('invalid_token');
    await tdb.owner.query('update refresh_tokens set revoked_at = now()');
    expect((await cp('secret123', next)).body.error.code).toBe('invalid_token');
    const pw = await tdb.owner.query('select password_hash from staff_users');
    expect(pw.rows[0].password_hash).toMatch(/^\$argon2id/);
    expect((await login('ahmed@mail.com', 'secret123')).status).toBe(200); // unchanged
  });

  it('change-password is limited to 5/min per user -> 429', async () => {
    const s = await signup();
    const auth = { Authorization: `Bearer ${s.body.accessToken}` };
    const cp = () =>
      http()
        .post('/auth/change-password')
        .set(auth)
        .send({ currentPassword: 'wrong-wrong', newPassword: 'brandnew123', refreshToken: s.body.refreshToken });
    for (let i = 0; i < 5; i++) expect((await cp()).status).toBe(400);
    const sixth = await cp();
    expect(sixth.status).toBe(429);
    expect(sixth.body.error.code).toBe('rate_limited');
  });

  it('signup is limited to 5 per 10 minutes per IP -> 429', async () => {
    for (let i = 0; i < 5; i++) expect((await signup(`s${i}@mail.com`)).status).toBe(201);
    const sixth = await signup('s5@mail.com');
    expect(sixth.status).toBe(429);
    expect(sixth.body.error.code).toBe('rate_limited');
    const n = await tdb.owner.query('select count(*)::int n from tenants');
    expect(n.rows[0].n).toBe(5);
  });

  it('login throttle keys emails by hash and stops counting them once the IP is blocked', async () => {
    for (let i = 0; i < 10; i++) expect((await login(`u${i}@mail.com`, 'wrongpass1')).status).toBe(401);
    for (let i = 0; i < 3; i++) expect((await login('Victim@Mail.com', 'wrongpass1')).status).toBe(429);
    expect(await redis.get(`${prefix}:login:email:${emailKey('victim@mail.com')}`)).toBeNull();
    expect(await redis.get(`${prefix}:login:email:${emailKey(' u0@MAIL.com')}`)).toBe('1');
    const keys = await redis.keys(`${prefix}:*`);
    expect(keys.some((k) => k.includes('@'))).toBe(false);
  });

  it('logout is allowed while must_change_password is set', async () => {
    const s = await signup();
    await tdb.owner.query('update staff_users set must_change_password = true');
    const out = await http().post('/auth/logout').send({ refreshToken: s.body.refreshToken });
    expect(out.status).toBe(204);
  });

  it('login is limited to 5/min per email -> 429 rate_limited', async () => {
    await signup();
    for (let i = 0; i < 5; i++) expect((await login('ahmed@mail.com', 'wrongpass1')).status).toBe(401);
    const sixth = await login('Ahmed@mail.com', 'secret123');
    expect(sixth.status).toBe(429);
    expect(sixth.body.error.code).toBe('rate_limited');
  });

  it('login is limited to 10/min per IP across emails', async () => {
    for (let i = 0; i < 10; i++) expect((await login(`u${i}@mail.com`, 'wrongpass1')).status).toBe(401);
    expect((await login('u11@mail.com', 'wrongpass1')).status).toBe(429);
  });

  describe('trust proxy', () => {
    let proxied: INestApplication;
    let proxiedPrefix: string;
    beforeAll(async () => {
      ({ app: proxied, rateLimitPrefix: proxiedPrefix } = await createTestApp(tdb, { trustProxy: 1 }));
    }, 120_000);
    afterAll(async () => {
      const keys = await redis.keys(`${proxiedPrefix}:*`);
      if (keys.length) await redis.del(...keys);
      await proxied?.close();
    }, 120_000);
    const loginFrom = (a: INestApplication, xff: string, n: number) =>
      request(a.getHttpServer())
        .post('/auth/login')
        .set('X-Forwarded-For', xff)
        .send({ email: `p${n}@mail.com`, password: 'wrongpass1', deviceName: 'x' });

    it('TRUST_PROXY=1: different client IPs get independent per-IP counters', async () => {
      for (let i = 0; i < 10; i++) expect((await loginFrom(proxied, '1.1.1.1', i)).status).toBe(401);
      expect((await loginFrom(proxied, '1.1.1.1', 99)).status).toBe(429);
      expect((await loginFrom(proxied, '2.2.2.2', 100)).status).toBe(401);
    });

    it('unset: X-Forwarded-For is ignored, so spoofing cannot bypass the IP limit', async () => {
      for (let i = 0; i < 10; i++) expect((await loginFrom(app, `9.9.9.${i}`, i)).status).toBe(401);
      expect((await loginFrom(app, '8.8.8.8', 99)).status).toBe(429);
    });
  });
});
