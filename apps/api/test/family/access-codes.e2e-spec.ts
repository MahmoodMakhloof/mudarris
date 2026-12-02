import { Controller, Get, INestApplication, Req } from '@nestjs/common';
import { GUARDS_METADATA } from '@nestjs/common/constants';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { IS_PUBLIC } from '../../src/auth/public.decorator';
import { FamilyAuthenticated } from '../../src/family/family-auth.decorator';
import { FamilyAuthGuard, FamilyContext } from '../../src/family/family-auth.guard';
import { FamilyController } from '../../src/family/family.controller';
import { FamilyRedeemController } from '../../src/family/family-redeem.controller';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

// A family controller route with no per-route decorators: the class-level marker alone must demand a device token.
@Controller('family-probe')
@FamilyAuthenticated()
class FamilyProbeController {
  @Get('bare')
  bare(@Req() req: { family: FamilyContext }) {
    return { studentId: req.family.studentId };
  }
}

describe('access codes & family devices', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { controllers: [FamilyProbeController] }));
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
  const family = (t: string) => ({ Authorization: `Family ${t}` });

  async function signup(email: string) {
    const r = await http().post('/auth/signup').send({ email, password: 'secret123', displayName: 'Owner', teacherName: 'Mr T' , acceptTerms: true });
    return r.body as { accessToken: string; tenant: { id: string } };
  }
  async function student(token: string, name = 'Omar') {
    return (await http().post('/students').set(bearer(token)).send({ name })).body as { id: string };
  }
  async function codes(token: string, id: string) {
    const r = await http().get(`/students/${id}/access-codes`).set(bearer(token));
    expect(r.status).toBe(200);
    return r.body as { parent: string; student: string };
  }
  const redeem = (code: string, deviceName = 'Phone') => http().post('/family/redeem').send({ code, deviceName });

  it('redeems formatted, lowercase and O/0-confused input; /family/me returns the student', async () => {
    const a = await signup('a@mail.com');
    const s = await student(a.accessToken);
    const c = await codes(a.accessToken, s.id);
    expect(c.parent).toMatch(/^[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4}$/);

    const confused = c.parent.replace(/0/g, 'O').replace(/1/g, 'l');
    for (const input of [c.parent, c.parent.toLowerCase(), confused]) {
      const r = await redeem(input);
      expect(r.status).toBe(200);
      expect(r.body.scope).toBe('parent');
      expect(r.body.student).toEqual({ id: s.id, name: 'Omar' });
      expect(r.body.tenant).toEqual({ id: a.tenant.id, displayName: 'Mr T' });
      const me = await http().get('/family/me').set(family(r.body.deviceToken));
      expect(me.status).toBe(200);
      expect(me.body).toEqual({ scope: 'parent', student: { id: s.id, name: 'Omar' }, tenant: { id: a.tenant.id, displayName: 'Mr T' } });
    }
    const st = await redeem(c.student);
    expect(st.body.scope).toBe('student');
    expect((await http().get('/family/me').set(family(st.body.deviceToken))).body.scope).toBe('student');
  });

  it('audits redemption and stores only hashes / ciphertext', async () => {
    const a = await signup('a@mail.com');
    const s = await student(a.accessToken);
    const c = await codes(a.accessToken, s.id);
    const r = await redeem(c.parent, 'Pixel');
    const aud = await tdb.owner.query("select actor_type, actor_id, data from audit_log where action='family_device.redeemed'");
    expect(aud.rows).toHaveLength(1);
    expect(aud.rows[0].actor_type).toBe('family');
    expect(aud.rows[0].data).toEqual({ scope: 'parent', device_name: 'Pixel' });
    const dev = await tdb.owner.query('select id, token_hash from family_devices');
    expect(aud.rows[0].actor_id).toBe(dev.rows[0].id);
    expect(dev.rows[0].token_hash.toString('base64url')).not.toBe(r.body.deviceToken);

    const raw = c.parent.replace(/-/g, '');
    const row = await tdb.owner.query('select code_enc, code_hmac from access_codes where student_id=$1 and scope=$2', [s.id, 'parent']);
    expect(row.rows[0].code_enc.toString('utf8')).not.toContain(raw);
    expect(row.rows[0].code_enc.toString('latin1')).not.toContain(raw);
    expect(row.rows[0].code_enc.length).toBe(12 + 16 + 12);
  });

  it('rotation revokes devices, kills the old code, and the new code works', async () => {
    const a = await signup('a@mail.com');
    const s = await student(a.accessToken);
    const old = await codes(a.accessToken, s.id);
    const dev = (await redeem(old.parent)).body.deviceToken as string;
    const other = (await redeem(old.student)).body.deviceToken as string;

    const rot = await http().post(`/students/${s.id}/access-codes/parent/rotate`).set(bearer(a.accessToken));
    expect(rot.status).toBe(201);
    expect(rot.body.code).toMatch(/^[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4}$/);
    expect(rot.body.code).not.toBe(old.parent);

    const me = await http().get('/family/me').set(family(dev));
    expect(me.status).toBe(401);
    expect(me.body.error.code).toBe('unauthorized');
    expect((await http().get('/family/me').set(family(other))).status).toBe(200); // other scope untouched
    const oldRedeem = await redeem(old.parent);
    expect(oldRedeem.status).toBe(404);
    expect(oldRedeem.body.error.code).toBe('invalid_code');
    expect((await redeem(rot.body.code)).status).toBe(200);
    expect((await codes(a.accessToken, s.id)).parent).toBe(rot.body.code);

    const rows = await tdb.owner.query('select active, rotated_at from access_codes where student_id=$1 and scope=$2 order by created_at', [s.id, 'parent']);
    expect(rows.rows.map((r) => r.active)).toEqual([false, true]);
    expect(rows.rows[0].rotated_at).not.toBeNull();
    const aud = await tdb.owner.query("select actor_type, data from audit_log where action='access_code.rotated'");
    expect(aud.rows).toEqual([{ actor_type: 'staff', data: { scope: 'parent' } }]);
  });

  it('device list never leaks hashes; revoke kills the token', async () => {
    const a = await signup('a@mail.com');
    const s = await student(a.accessToken);
    const c = await codes(a.accessToken, s.id);
    const tok = (await redeem(c.parent, 'Tab')).body.deviceToken as string;
    const list = await http().get(`/students/${s.id}/devices`).set(bearer(a.accessToken));
    expect(list.status).toBe(200);
    expect(list.body).toHaveLength(1);
    expect(Object.keys(list.body[0]).sort()).toEqual(['device_name', 'id', 'last_seen_at', 'revoked_at', 'scope']);
    expect(list.body[0].device_name).toBe('Tab');
    expect(JSON.stringify(list.body)).not.toContain(tok);

    const del = await http().delete(`/students/${s.id}/devices/${list.body[0].id}`).set(bearer(a.accessToken));
    expect(del.status).toBe(204);
    expect((await http().get('/family/me').set(family(tok))).status).toBe(401);
    const after = await http().get(`/students/${s.id}/devices`).set(bearer(a.accessToken));
    expect(after.body[0].revoked_at).not.toBeNull();
    const aud = await tdb.owner.query("select actor_type from audit_log where action='family_device.revoked'");
    expect(aud.rows).toEqual([{ actor_type: 'staff' }]);
    expect((await http().delete(`/students/${s.id}/devices/${list.body[0].id}`).set(bearer(a.accessToken))).status).toBe(404);
  });

  it('family tokens and staff JWTs are not interchangeable', async () => {
    const a = await signup('a@mail.com');
    const s = await student(a.accessToken);
    const c = await codes(a.accessToken, s.id);
    const tok = (await redeem(c.parent)).body.deviceToken as string;
    expect((await http().get('/students').set({ Authorization: `Bearer ${tok}` })).status).toBe(401);
    expect((await http().get('/students').set(family(tok))).status).toBe(401);
    expect((await http().get('/family/me').set(bearer(a.accessToken))).status).toBe(401);
    expect((await http().get('/family/me').set(family(a.accessToken))).status).toBe(401);
    expect((await http().get('/family/me')).status).toBe(401);
    expect((await http().get('/family/me').set(family('x'.repeat(43)))).status).toBe(401);
  });

  it('family routes require a device token class-wide; only redeem is public', async () => {
    expect(Reflect.getMetadata(GUARDS_METADATA, FamilyController)).toContain(FamilyAuthGuard);
    expect(Reflect.getMetadata(IS_PUBLIC, FamilyRedeemController)).toBeUndefined();
    const a = await signup('a@mail.com');
    const s = await student(a.accessToken);
    const tok = (await redeem((await codes(a.accessToken, s.id)).parent)).body.deviceToken as string;
    expect((await http().get('/family-probe/bare')).status).toBe(401);
    expect((await http().get('/family-probe/bare').set(bearer(a.accessToken))).status).toBe(401);
    const ok = await http().get('/family-probe/bare').set(family(tok));
    expect(ok.status).toBe(200);
    expect(ok.body).toEqual({ studentId: s.id });
  });

  it('last_seen_at is set once and not rewritten within the hour', async () => {
    const a = await signup('a@mail.com');
    const s = await student(a.accessToken);
    const tok = (await redeem((await codes(a.accessToken, s.id)).parent)).body.deviceToken as string;
    await http().get('/family/me').set(family(tok));
    const t1 = (await tdb.owner.query('select last_seen_at from family_devices')).rows[0].last_seen_at;
    expect(t1).not.toBeNull();
    await http().get('/family/me').set(family(tok));
    const t2 = (await tdb.owner.query('select last_seen_at from family_devices')).rows[0].last_seen_at;
    expect(t2.getTime()).toBe(t1.getTime());
    await tdb.owner.query("update family_devices set last_seen_at = now() - interval '2 hours'");
    await http().get('/family/me').set(family(tok));
    const t3 = (await tdb.owner.query('select last_seen_at from family_devices')).rows[0].last_seen_at;
    expect(Date.now() - t3.getTime()).toBeLessThan(60_000);
  });

  it('brute force: 11th redeem in a minute is 429; failures are indistinguishable', async () => {
    const a = await signup('a@mail.com');
    const b = await signup('b@mail.com');
    const sa = await student(a.accessToken);
    const sb = await student(b.accessToken);
    const rotatedCode = (await codes(b.accessToken, sb.id)).parent;
    await http().post(`/students/${sb.id}/access-codes/parent/rotate`).set(bearer(b.accessToken));
    void sa;

    const rnd = await redeem('ZZZZ-ZZZZ-ZZZZ');
    const rot = await redeem(rotatedCode);
    const bad = await redeem('???');
    expect(rnd.status).toBe(404);
    expect(rnd.body).toEqual({ error: { code: 'invalid_code', message: expect.any(String) } });
    expect(rot.body).toEqual(rnd.body);
    expect(bad.status).toBe(404);
    expect(bad.body).toEqual(rnd.body);
    expect((await http().post('/family/redeem').send({})).body).toEqual(rnd.body);

    for (let i = 0; i < 5; i++) await redeem('ZZZZ-ZZZZ-ZZZZ'); // 4 + 5 = 9 so far incl. {}; the 10th is allowed
    expect((await redeem('ZZZZ-ZZZZ-ZZZZ')).status).toBe(404);
    expect((await redeem('ZZZZ-ZZZZ-ZZZZ')).status).toBe(429);
  });

  it('cross-tenant student ids are 404 on every code/device route', async () => {
    const a = await signup('a@mail.com');
    const b = await signup('b@mail.com');
    const sb = await student(b.accessToken);
    const t = bearer(a.accessToken);
    expect((await http().get(`/students/${sb.id}/access-codes`).set(t)).status).toBe(404);
    expect((await http().post(`/students/${sb.id}/access-codes/parent/rotate`).set(t)).status).toBe(404);
    expect((await http().get(`/students/${sb.id}/devices`).set(t)).status).toBe(404);
    const r = await http().get(`/students/${sb.id}/access-codes`).set(t);
    expect(r.body.error.code).toBe('not_found');
  });

  it('concurrent rotations of one scope: never 500, exactly one active code afterwards', async () => {
    const a = await signup('a@mail.com');
    const s = await student(a.accessToken);
    const rs = await Promise.all(
      Array.from({ length: 6 }, () => http().post(`/students/${s.id}/access-codes/parent/rotate`).set(bearer(a.accessToken))),
    );
    for (const r of rs) expect([201, 409]).toContain(r.status);
    expect(rs.some((r) => r.status === 201)).toBe(true);
    const active = await tdb.owner.query(
      "select count(*)::int n from access_codes where student_id=$1 and scope='parent' and active",
      [s.id],
    );
    expect(active.rows[0].n).toBe(1);
    const last = rs.filter((r) => r.status === 201).map((r) => r.body.code);
    expect(last).toContain((await codes(a.accessToken, s.id)).parent);
  });

  it('teacher A cannot revoke tenant B\'s device (404) and B\'s device keeps working', async () => {
    const a = await signup('a@mail.com');
    const b = await signup('b@mail.com');
    const sa = await student(a.accessToken);
    const sb = await student(b.accessToken);
    const tok = (await redeem((await codes(b.accessToken, sb.id)).parent)).body.deviceToken as string;
    const devB = (await http().get(`/students/${sb.id}/devices`).set(bearer(b.accessToken))).body[0].id as string;
    for (const path of [`/students/${sb.id}/devices/${devB}`, `/students/${sa.id}/devices/${devB}`]) {
      const r = await http().delete(path).set(bearer(a.accessToken));
      expect(r.status).toBe(404);
      expect(r.body.error.code).toBe('not_found');
    }
    expect((await http().delete(`/students/${sa.id}/devices/not-a-uuid`).set(bearer(a.accessToken))).status).toBe(404);
    const row = await tdb.owner.query('select revoked_at from family_devices where id=$1', [devB]);
    expect(row.rows[0].revoked_at).toBeNull();
    expect((await http().get('/family/me').set(family(tok))).status).toBe(200);
    const aud = await tdb.owner.query("select 1 from audit_log where action='family_device.revoked'");
    expect(aud.rowCount).toBe(0);
  });

  it('assistants need manage_access_codes', async () => {
    const a = await signup('a@mail.com');
    const s = await student(a.accessToken);
    const mk = await http().post('/staff').set(bearer(a.accessToken)).send({ email: 'x@mail.com', displayName: 'X', role: 'assistant', permissions: ['view_students'] });
    const login = await http().post('/auth/login').send({ email: 'x@mail.com', password: mk.body.initialPassword });
    const ch = await http().post('/auth/change-password').set(bearer(login.body.accessToken)).send({ currentPassword: mk.body.initialPassword, newPassword: 'newsecret123', refreshToken: login.body.refreshToken });
    expect(ch.status).toBe(204);
    const re = await http().post('/auth/refresh').send({ refreshToken: login.body.refreshToken });
    const t = bearer(re.body.accessToken);
    expect((await http().get(`/students/${s.id}`).set(t)).status).toBe(200);
    expect((await http().get(`/students/${s.id}/access-codes`).set(t)).status).toBe(403);
  });
});
