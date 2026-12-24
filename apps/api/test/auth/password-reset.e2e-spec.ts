import { createHash } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { EMAIL_SENDER } from '../../src/email/email-sender';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { FakeEmailSender } from '../support/fakes';

/** Phase 2d Task 9 (Review Focus 5): staff password reset by email. No network: FakeEmailSender. */
describe('staff password reset', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let now = Date.parse('2026-12-01T10:00:00Z');
  const email = () => app.get<FakeEmailSender>(EMAIL_SENDER);

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, {
      trustProxy: 1,
      overrides: [{ token: CLOCK, value: () => now }],
    }));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    now = Date.parse('2026-12-01T10:00:00Z');
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
    await email().settled();
    email().reset();
  });

  let ipSeq = 0;
  /** A distinct client IP per call unless one is given, so the per-IP limit only bites where a test wants it. */
  const http = () => request(app.getHttpServer());
  const requestReset = (body: unknown, ip = `10.0.${Math.floor(++ipSeq / 250)}.${ipSeq % 250}`) =>
    http().post('/auth/password-reset/request').set('X-Forwarded-For', ip).send(body as object);
  const confirm = (token: string, newPassword: string, ip = `10.1.${Math.floor(++ipSeq / 250)}.${ipSeq % 250}`) =>
    http().post('/auth/password-reset/confirm').set('X-Forwarded-For', ip).send({ token, newPassword });
  const signup = async (mail = 'ahmed@mail.com', password = 'secret123') => {
    const res = await http().post('/auth/signup').send({ email: mail, password, displayName: 'Ahmed', teacherName: 'Mr Ahmed' , acceptTerms: true });
    expect(res.status).toBe(201);
    return res.body as { accessToken: string; refreshToken: string; user: { id: string }; tenant: { id: string } };
  };
  const login = (mail: string, password: string) => http().post('/auth/login').send({ email: mail, password, deviceName: 'test' });
  /** The token, read from the (fake) email's link fragment. */
  const tokenFromLastEmail = async () => {
    await email().settled();
    const text = email().sent[email().sent.length - 1].text;
    const m = /\/reset-password#token=([A-Za-z0-9_-]+)/.exec(text);
    expect(m).not.toBeNull();
    return m![1];
  };
  const headerNames = (h: Record<string, unknown>) =>
    Object.keys(h)
      .filter((k) => !['date', 'etag', 'x-ratelimit-remaining', 'x-ratelimit-reset', 'content-length'].includes(k))
      .sort();

  it('existing, unknown, disabled and malformed requests all answer 202 {"status":"sent"} with the same headers; one email only', async () => {
    await signup('ahmed@mail.com');
    const staff = await signup('disabled@mail.com');
    await tdb.owner.query(`update memberships set status = 'disabled' where user_id = $1`, [staff.user.id]);

    const real = await requestReset({ email: 'Ahmed@Mail.com ' });
    const unknown = await requestReset({ email: 'nobody@mail.com' });
    const disabled = await requestReset({ email: 'disabled@mail.com' });
    const malformed = await requestReset({ email: 'not-an-email', extra: 1 });
    const empty = await requestReset({});
    for (const r of [real, unknown, disabled, malformed, empty]) {
      expect(r.status).toBe(202);
      expect(r.body).toEqual({ status: 'sent' });
      expect(r.text).toBe(real.text);
      expect(headerNames(r.headers)).toEqual(headerNames(real.headers));
    }
    await email().settled();
    expect(email().sent).toHaveLength(1);
    expect(email().sent[0].to).toBe('ahmed@mail.com');
    const audits = await tdb.owner.query(`select action, tenant_id from audit_log where action = 'auth.password_reset_requested'`);
    expect(audits.rows).toHaveLength(1);
    const { rows } = await tdb.owner.query('select count(*)::int n from password_reset_tokens');
    expect(rows[0].n).toBe(1);
  });

  it('a server that sends no mail says so to everybody alike, and makes no link that nobody would get', async () => {
    await signup('ahmed@mail.com');
    email().delivers = false;
    for (const mail of ['ahmed@mail.com', 'nobody@mail.com', 'not-an-email']) {
      const r = await requestReset({ email: mail });
      expect(r.status).toBe(202);
      expect(r.body).toEqual({ status: 'email_off' });
    }
    await email().settled();
    expect(email().sent).toEqual([]);
    expect((await tdb.owner.query('select count(*)::int n from password_reset_tokens')).rows[0].n).toBe(0);
  });

  it('M2: a sender that throws synchronously never changes the 202', async () => {
    await signup();
    const spy = jest.spyOn(email(), 'send').mockImplementationOnce(() => {
      throw new Error('sync boom');
    });
    try {
      const r = await requestReset({ email: 'ahmed@mail.com' });
      expect(r.status).toBe(202);
      expect(r.body).toEqual({ status: 'sent' });
      await new Promise((res) => setImmediate(res));
      expect(spy).toHaveBeenCalledTimes(1);
    } finally {
      spy.mockRestore();
    }
  });

  it('the email is Arabic, valid 30 minutes, and links to APP_WEB_URL/reset-password#token=...', async () => {
    await signup();
    await requestReset({ email: 'ahmed@mail.com' });
    await email().settled();
    const m = email().sent[0];
    expect(m.subject).toBe('تغيير كلمة السر في مدرِس');
    expect(m.text).toContain('30 دقيقة');
    expect(m.text).toContain(`${loadEnv().APP_WEB_URL}/reset-password#token=`);
    expect(m.text).toMatch(/لو مش إنت اللي طلبت/);
  });

  it('stores only sha256(token) (32 random bytes, base64url), expiring in 30 min', async () => {
    const s = await signup();
    await requestReset({ email: 'ahmed@mail.com' });
    const token = await tokenFromLastEmail();
    expect(Buffer.from(token, 'base64url')).toHaveLength(32);
    const { rows } = await tdb.owner.query('select user_id, token_hash, created_at, expires_at, used_at from password_reset_tokens');
    expect(rows).toHaveLength(1);
    expect(rows[0].user_id).toBe(s.user.id);
    expect(Buffer.compare(rows[0].token_hash, createHash('sha256').update(token).digest())).toBe(0);
    expect(rows[0].token_hash.toString('utf8')).not.toContain(token);
    expect(new Date(rows[0].expires_at).getTime()).toBe(now + 30 * 60_000);
    expect(rows[0].used_at).toBeNull();
  });

  it('confirm succeeds once (204); a replay is 400 invalid_token; login works with the new password', async () => {
    await signup();
    await requestReset({ email: 'ahmed@mail.com' });
    const token = await tokenFromLastEmail();
    expect((await confirm(token, 'brandnew123')).status).toBe(204);
    const again = await confirm(token, 'another123');
    expect(again.status).toBe(400);
    expect(again.body).toEqual({ error: { code: 'invalid_token', message: 'Invalid or expired reset link' } });
    expect((await login('ahmed@mail.com', 'secret123')).status).toBe(401);
    const ok = await login('ahmed@mail.com', 'brandnew123');
    expect(ok.status).toBe(200);
    expect(ok.body.mustChangePassword).toBe(false);
    const audits = await tdb.owner.query(`select tenant_id from audit_log where action = 'auth.password_reset'`);
    expect(audits.rows).toHaveLength(1);
    expect(audits.rows[0].tenant_id).toEqual(expect.any(String));
  });

  it('an unknown or garbage token is 400 invalid_token; a weak new password is 400 validation_failed', async () => {
    const r = await confirm('nope', 'brandnew123');
    expect(r.status).toBe(400);
    expect(r.body.error.code).toBe('invalid_token');
    await signup();
    await requestReset({ email: 'ahmed@mail.com' });
    const token = await tokenFromLastEmail();
    const weak = await confirm(token, 'short');
    expect(weak.status).toBe(400);
    expect(weak.body.error.code).toBe('validation_failed');
    // The weak attempt did not burn the token.
    expect((await confirm(token, 'brandnew123')).status).toBe(204);
  });

  it('two concurrent confirms -> exactly one 204', async () => {
    await signup();
    await requestReset({ email: 'ahmed@mail.com' });
    const token = await tokenFromLastEmail();
    const rs = await Promise.all([confirm(token, 'brandnew123'), confirm(token, 'otherpass123')]);
    expect(rs.map((r) => r.status).sort()).toEqual([204, 400]);
  });

  it('expires at 30 min + 1 s (injected clock); a second request voids the first token', async () => {
    await signup();
    await requestReset({ email: 'ahmed@mail.com' });
    const t1 = await tokenFromLastEmail();
    now += 30 * 60_000 + 1000;
    expect((await confirm(t1, 'brandnew123')).body.error.code).toBe('invalid_token');

    now = Date.parse('2026-12-01T12:00:00Z');
    await requestReset({ email: 'ahmed@mail.com' });
    const t2 = await tokenFromLastEmail();
    await requestReset({ email: 'ahmed@mail.com' });
    const t3 = await tokenFromLastEmail();
    expect(t3).not.toBe(t2);
    expect((await confirm(t2, 'brandnew123')).body.error.code).toBe('invalid_token');
    expect((await confirm(t3, 'brandnew123')).status).toBe(204);
  });

  it('after confirm: every refresh token is revoked, staff_devices deleted, other reset tokens voided', async () => {
    const s = await signup();
    const second = await login('ahmed@mail.com', 'secret123');
    const put = await http()
      .put('/devices/push-token')
      .set('Authorization', `Bearer ${s.accessToken}`)
      .send({ token: 'staff-fcm-token-1', platform: 'android' });
    expect(put.status).toBe(204);
    await requestReset({ email: 'ahmed@mail.com' });
    const token = await tokenFromLastEmail();
    expect((await confirm(token, 'brandnew123')).status).toBe(204);

    const live = await tdb.owner.query('select count(*)::int n from refresh_tokens where user_id = $1 and revoked_at is null', [s.user.id]);
    expect(live.rows[0].n).toBe(0);
    for (const rt of [s.refreshToken, second.body.refreshToken]) {
      expect((await http().post('/auth/refresh').send({ refreshToken: rt })).status).toBe(401);
    }
    const devices = await tdb.owner.query('select count(*)::int n from staff_devices where user_id = $1', [s.user.id]);
    expect(devices.rows[0].n).toBe(0);
    const open = await tdb.owner.query('select count(*)::int n from password_reset_tokens where used_at is null');
    expect(open.rows[0].n).toBe(0);
  });

  it('change-password voids outstanding reset tokens', async () => {
    const s = await signup();
    await requestReset({ email: 'ahmed@mail.com' });
    const token = await tokenFromLastEmail();
    const cp = await http()
      .post('/auth/change-password')
      .set('Authorization', `Bearer ${s.accessToken}`)
      .send({ currentPassword: 'secret123', newPassword: 'changed123', refreshToken: s.refreshToken });
    expect(cp.status).toBe(204);
    expect((await confirm(token, 'brandnew123')).body.error.code).toBe('invalid_token');
  });

  it('request: the 6th per IP in 15 min is 429; the 4th per email in an hour is 429 with the same body', async () => {
    const ip = '203.0.113.7';
    for (let i = 0; i < 5; i++) expect((await requestReset({ email: `x${i}@mail.com` }, ip)).status).toBe(202);
    const ipBlocked = await requestReset({ email: 'x9@mail.com' }, ip);
    expect(ipBlocked.status).toBe(429);
    expect(ipBlocked.body.error.code).toBe('rate_limited');

    for (let i = 0; i < 3; i++) expect((await requestReset({ email: 'victim@mail.com' })).status).toBe(202);
    const emailBlocked = await requestReset({ email: ' Victim@Mail.com' });
    expect(emailBlocked.status).toBe(429);
    expect(emailBlocked.body).toEqual(ipBlocked.body);
    // The per-email key is an hour long (Redis TTL), never the raw address.
    const keys = await redis.keys(`${prefix}*pwreset*`);
    const emailKeys = keys.filter((k) => k.includes('pwreset:email:'));
    expect(emailKeys.length).toBeGreaterThan(0);
    expect(keys.some((k) => k.toLowerCase().includes('victim'))).toBe(false);
    const ttl = await redis.pttl(emailKeys[0]);
    expect(ttl).toBeGreaterThan(15 * 60_000);
  });

  it('confirm: the 11th per IP in 15 min is 429', async () => {
    const ip = '203.0.113.8';
    for (let i = 0; i < 10; i++) expect((await confirm(`bad-${i}`, 'brandnew123', ip)).status).toBe(400);
    const r = await confirm('bad-x', 'brandnew123', ip);
    expect(r.status).toBe(429);
    expect(r.body.error.code).toBe('rate_limited');
  });
});
