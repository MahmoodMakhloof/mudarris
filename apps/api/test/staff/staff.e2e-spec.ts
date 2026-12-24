import { Controller, Get, INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { Permission } from '../../src/permissions/permission.enum';
import { ROLE_PRESETS } from '../../src/permissions/role-presets';
import { AuthenticatedOnly, RequirePermission } from '../../src/permissions/require-permission.decorator';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

// A route with neither @RequirePermission nor @Public: must fail closed for non-owners.
@Controller('guard-probe')
class ProbeController {
  @Get('bare')
  bare() {
    return { ok: true };
  }
  @Get('needs-reports')
  @RequirePermission(Permission.ViewReports)
  needsReports() {
    return { ok: true };
  }
}

// Class + handler requirements must add up (all required), never override each other.
@Controller('merge-probe')
@RequirePermission(Permission.ViewStudents)
class MergeProbeController {
  @Get('class-only')
  classOnly() {
    return { ok: true };
  }
  @Get('both')
  @RequirePermission(Permission.ViewReports)
  both() {
    return { ok: true };
  }
  @Get('authenticated')
  @AuthenticatedOnly()
  authenticated() {
    return { ok: true };
  }
}

describe('staff & permissions', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { controllers: [ProbeController, MergeProbeController] }));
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
    expect(r.status).toBe(201);
    return r.body as { accessToken: string; refreshToken: string; user: { id: string }; tenant: { id: string } };
  }
  async function createStaff(token: string, body: object) {
    return http().post('/staff').set(bearer(token)).send(body);
  }
  /** Logs in a freshly created staff member and completes the forced password change. */
  async function activeStaffSession(email: string, initialPassword: string) {
    const l = await http().post('/auth/login').send({ email, password: initialPassword });
    expect(l.status).toBe(200);
    expect(l.body.mustChangePassword).toBe(true);
    const c = await http()
      .post('/auth/change-password')
      .set(bearer(l.body.accessToken))
      .send({ currentPassword: initialPassword, newPassword: 'newsecret123', refreshToken: l.body.refreshToken });
    expect(c.status).toBe(204);
    const r = await http().post('/auth/refresh').send({ refreshToken: l.body.refreshToken });
    expect(r.status).toBe(200);
    return { ...r.body, user: l.body.user } as { accessToken: string; refreshToken: string; user: { id: string } };
  }

  it('owner creates a cashier: initialPassword once, preset permissions, must_change_password', async () => {
    const owner = await signup('owner@mail.com');
    const res = await createStaff(owner.accessToken, { email: 'Cash@Mail.com ', displayName: 'Cashier', role: 'cashier' });
    expect(res.status).toBe(201);
    expect(res.body.email).toBe('cash@mail.com');
    expect(res.body.initialPassword).toMatch(/^[A-Za-z0-9]{10}$/);
    const m = await tdb.owner.query(
      'select m.role, m.permissions, u.must_change_password from memberships m join staff_users u on u.id=m.user_id where u.id=$1',
      [res.body.id],
    );
    expect(m.rows[0].role).toBe('cashier');
    expect([...m.rows[0].permissions].sort()).toEqual([...ROLE_PRESETS.cashier].sort());
    // R15: the cashier preset can see the payments it collects / reopens.
    expect(m.rows[0].permissions).toEqual(expect.arrayContaining(['view_payments', 'edit_invoices', 'collect_payments']));
    expect(m.rows[0].must_change_password).toBe(true);
    const list = await http().get('/staff').set(bearer(owner.accessToken));
    expect(list.status).toBe(200);
    expect(list.body.map((s: { email: string }) => s.email).sort()).toEqual(['cash@mail.com', 'owner@mail.com']);
    expect(JSON.stringify(list.body)).not.toContain('initialPassword');
  });

  it('accepts explicit permissions; rejects invalid role/permissions/owner role with 400', async () => {
    const owner = await signup('owner@mail.com');
    const ok = await createStaff(owner.accessToken, {
      email: 'a@mail.com', displayName: 'A', role: 'assistant', permissions: ['view_students'],
    });
    expect(ok.status).toBe(201);
    const row = await tdb.owner.query('select permissions from memberships where user_id=$1', [ok.body.id]);
    expect(row.rows[0].permissions).toEqual(['view_students']);
    for (const bad of [
      { role: 'owner' },
      { role: 'janitor' },
      { role: 'cashier', permissions: ['fly_to_moon'] },
    ]) {
      const r = await createStaff(owner.accessToken, { email: 'b@mail.com', displayName: 'B', ...bad });
      expect(r.status).toBe(400);
      expect(r.body.error.code).toBe('validation_failed');
    }
  });

  it('duplicate email anywhere (even another tenant) -> 409 email_taken', async () => {
    const a = await signup('owner-a@mail.com');
    const b = await signup('owner-b@mail.com');
    expect((await createStaff(a.accessToken, { email: 'x@mail.com', displayName: 'X', role: 'cashier' })).status).toBe(201);
    const same = await createStaff(a.accessToken, { email: 'X@mail.com', displayName: 'X', role: 'cashier' });
    expect(same.status).toBe(409);
    expect(same.body.error.code).toBe('email_taken');
    const cross = await createStaff(b.accessToken, { email: 'x@mail.com', displayName: 'X', role: 'cashier' });
    expect(cross.status).toBe(409);
    const own = await createStaff(b.accessToken, { email: 'owner-a@mail.com', displayName: 'X', role: 'cashier' });
    expect(own.body.error.code).toBe('email_taken');
  });

  it('cashier: forced password change, then GET /staff is 403 forbidden', async () => {
    const owner = await signup('owner@mail.com');
    const c = await createStaff(owner.accessToken, { email: 'cash@mail.com', displayName: 'C', role: 'cashier' });
    const login = await http().post('/auth/login').send({ email: 'cash@mail.com', password: c.body.initialPassword });
    const blocked = await http().get('/staff').set(bearer(login.body.accessToken));
    expect(blocked.status).toBe(403);
    expect(blocked.body.error.code).toBe('must_change_password');
    const s = await activeStaffSession('cash@mail.com', c.body.initialPassword);
    const res = await http().get('/staff').set(bearer(s.accessToken));
    expect(res.status).toBe(403);
    expect(res.body.error.code).toBe('forbidden');
    const post = await createStaff(s.accessToken, { email: 'z@mail.com', displayName: 'Z', role: 'cashier' });
    expect(post.status).toBe(403);
    // AuthenticatedOnly routes stay open to any staff.
    expect((await http().get('/auth/me').set(bearer(s.accessToken))).status).toBe(200);
  });

  it('no token -> 401 on /staff; fail-closed probe routes', async () => {
    expect((await http().get('/staff')).status).toBe(401);
    const owner = await signup('owner@mail.com');
    const c = await createStaff(owner.accessToken, { email: 'cash@mail.com', displayName: 'C', role: 'cashier' });
    const s = await activeStaffSession('cash@mail.com', c.body.initialPassword);
    const bare = await http().get('/guard-probe/bare').set(bearer(s.accessToken));
    expect(bare.status).toBe(403);
    expect(bare.body.error.code).toBe('forbidden');
    // cashier preset lacks view_reports
    expect((await http().get('/guard-probe/needs-reports').set(bearer(s.accessToken))).status).toBe(403);
    // owner passes both
    expect((await http().get('/guard-probe/bare').set(bearer(owner.accessToken))).status).toBe(200);
    expect((await http().get('/guard-probe/needs-reports').set(bearer(owner.accessToken))).status).toBe(200);
    // public routes remain public
    expect((await http().get('/health')).status).toBe(200);
  });

  it('class-level and handler-level permissions are merged (all required)', async () => {
    const owner = await signup('owner@mail.com');
    const c = await createStaff(owner.accessToken, {
      email: 'cash@mail.com', displayName: 'C', role: 'cashier', permissions: ['view_reports'],
    });
    const s = await activeStaffSession('cash@mail.com', c.body.initialPassword);
    const get = (path: string) => http().get(`/merge-probe/${path}`).set(bearer(s.accessToken));
    // Only view_reports: the class-level view_students still applies to every route.
    for (const path of ['class-only', 'both', 'authenticated']) expect((await get(path)).status).toBe(403);
    await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({ permissions: ['view_students'] });
    expect((await get('class-only')).status).toBe(200);
    expect((await get('authenticated')).status).toBe(200);
    expect((await get('both')).status).toBe(403);
    await http()
      .patch(`/staff/${c.body.id}`)
      .set(bearer(owner.accessToken))
      .send({ permissions: ['view_students', 'view_reports'] });
    expect((await get('both')).status).toBe(200);
  });

  it('owner disables cashier: refresh -> 401, access token rejected at once, login fails; re-enable works', async () => {
    const owner = await signup('owner@mail.com');
    const c = await createStaff(owner.accessToken, { email: 'cash@mail.com', displayName: 'C', role: 'cashier' });
    const s = await activeStaffSession('cash@mail.com', c.body.initialPassword);
    const p = await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({ status: 'disabled' });
    expect(p.status).toBe(200);
    expect((await http().post('/auth/refresh').send({ refreshToken: s.refreshToken })).status).toBe(401);
    const me = await http().get('/auth/me').set(bearer(s.accessToken));
    expect(me.status).toBe(401);
    expect((await http().post('/auth/login').send({ email: 'cash@mail.com', password: 'newsecret123' })).status).toBe(401);
    const live = await tdb.owner.query('select count(*)::int n from refresh_tokens where user_id=$1 and revoked_at is null', [c.body.id]);
    expect(live.rows[0].n).toBe(0);
    const re = await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({ status: 'active' });
    expect(re.status).toBe(200);
    expect((await http().post('/auth/login').send({ email: 'cash@mail.com', password: 'newsecret123' })).status).toBe(200);
  });

  it('PATCH changes role/permissions; applies to the access token after refresh', async () => {
    const owner = await signup('owner@mail.com');
    const c = await createStaff(owner.accessToken, { email: 'cash@mail.com', displayName: 'C', role: 'cashier' });
    const s = await activeStaffSession('cash@mail.com', c.body.initialPassword);
    expect((await http().get('/guard-probe/needs-reports').set(bearer(s.accessToken))).status).toBe(403);
    const p = await http()
      .patch(`/staff/${c.body.id}`)
      .set(bearer(owner.accessToken))
      .send({ permissions: ['view_reports'] });
    expect(p.status).toBe(200);
    expect(p.body.permissions).toEqual(['view_reports']);
    const r = await http().post('/auth/refresh').send({ refreshToken: s.refreshToken });
    expect((await http().get('/guard-probe/needs-reports').set(bearer(r.body.accessToken))).status).toBe(200);
    // Changing only the role resets permissions to the new role's preset.
    const p2 = await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({ role: 'assistant' });
    expect([...p2.body.permissions].sort()).toEqual([...ROLE_PRESETS.assistant].sort());
    expect((await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({})).status).toBe(400);
    expect((await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({ role: 'owner' })).status).toBe(400);
  });

  it('PATCH with the unchanged role keeps custom permissions; an actual role change resets them', async () => {
    const owner = await signup('owner@mail.com');
    const c = await createStaff(owner.accessToken, {
      email: 'cash@mail.com', displayName: 'C', role: 'cashier', permissions: ['view_reports'],
    });
    const same = await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({ role: 'cashier' });
    expect(same.status).toBe(200);
    expect(same.body.permissions).toEqual(['view_reports']);
    const row = await tdb.owner.query('select role, permissions from memberships where user_id=$1', [c.body.id]);
    expect(row.rows[0]).toEqual({ role: 'cashier', permissions: ['view_reports'] });
    const changes = await tdb.owner.query("select 1 from audit_log where action = 'staff.permissions_changed'");
    expect(changes.rowCount).toBe(0);
    // An explicit permissions list still wins over the preset on a real role change.
    const both = await http()
      .patch(`/staff/${c.body.id}`)
      .set(bearer(owner.accessToken))
      .send({ role: 'assistant', permissions: ['view_students'] });
    expect(both.body).toMatchObject({ role: 'assistant', permissions: ['view_students'] });
    const reset = await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({ role: 'cashier' });
    expect([...reset.body.permissions].sort()).toEqual([...ROLE_PRESETS.cashier].sort());
  });

  it('owner membership cannot be edited or disabled (403); unknown or other-tenant id is 404', async () => {
    const a = await signup('owner-a@mail.com');
    const b = await signup('owner-b@mail.com');
    const c = await createStaff(a.accessToken, { email: 'cash@mail.com', displayName: 'C', role: 'cashier' });
    const own = await http().patch(`/staff/${a.user.id}`).set(bearer(a.accessToken)).send({ status: 'disabled' });
    expect(own.status).toBe(403);
    expect(own.body.error.code).toBe('forbidden');
    const cross = await http().patch(`/staff/${c.body.id}`).set(bearer(b.accessToken)).send({ status: 'disabled' });
    expect(cross.status).toBe(404);
    expect(cross.body.error.code).toBe('not_found');
    const missing = await http().patch('/staff/018f0000-0000-7000-8000-000000000000').set(bearer(a.accessToken)).send({ status: 'disabled' });
    expect(missing.status).toBe(404);
    expect((await http().patch('/staff/not-a-uuid').set(bearer(a.accessToken)).send({ status: 'disabled' })).status).toBe(404);
    const still = await tdb.owner.query('select status from memberships where user_id=$1', [c.body.id]);
    expect(still.rows[0].status).toBe('active');
    // B's list never shows A's staff
    const list = await http().get('/staff').set(bearer(b.accessToken));
    expect(list.body.map((s: { email: string }) => s.email)).toEqual(['owner-b@mail.com']);
  });

  it('audits created / permissions_changed / disabled / enabled with the calling user as actor', async () => {
    const owner = await signup('owner@mail.com');
    const c = await createStaff(owner.accessToken, { email: 'cash@mail.com', displayName: 'C', role: 'cashier' });
    await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({ permissions: ['view_students'] });
    await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({ status: 'disabled' });
    await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({ status: 'active' });
    await http().patch(`/staff/${c.body.id}`).set(bearer(owner.accessToken)).send({ status: 'active' }); // no-op
    const r = await tdb.owner.query(
      "select action, actor_id, entity_id, tenant_id, data from audit_log where action like 'staff.%' order by id",
    );
    expect(r.rows.map((x) => x.action)).toEqual([
      'staff.created',
      'staff.permissions_changed',
      'staff.disabled',
      'staff.enabled',
    ]);
    expect(r.rows[3].tenant_id).toBe(owner.tenant.id);
    for (const row of r.rows) {
      expect(row.actor_id).toBe(owner.user.id);
      expect(row.entity_id).toBe(c.body.id);
    }
    expect(r.rows[0].data).toEqual({ email: 'cash@mail.com', role: 'cashier' });
    expect(r.rows[1].data.before.permissions.sort()).toEqual([...ROLE_PRESETS.cashier].sort());
    expect(r.rows[1].data.after.permissions).toEqual(['view_students']);
  });

  it('a member who forgot his password gets a new one from the teacher, and the old one is over everywhere', async () => {
    const owner = await signup('owner@mail.com');
    const c = await createStaff(owner.accessToken, { email: 'cash@mail.com', displayName: 'C', role: 'cashier' });
    const his = await activeStaffSession('cash@mail.com', c.body.initialPassword);
    await tdb.owner.query("insert into staff_devices(id, tenant_id, user_id, push_token) values (gen_random_uuid(), $1, $2, 'push-1')", [owner.tenant.id, c.body.id]);
    const again = (id: string, token = owner.accessToken) => http().post(`/staff/${id}/password`).set(bearer(token)).send();

    const r = await again(c.body.id);
    expect(r.status).toBe(200);
    expect(r.body).toEqual({ id: c.body.id, email: 'cash@mail.com', initialPassword: expect.stringMatching(/^[A-Za-z0-9]{10}$/) });
    expect((await http().post('/auth/login').send({ email: 'cash@mail.com', password: 'newsecret123' })).status).toBe(401);
    expect((await http().post('/auth/refresh').send({ refreshToken: his.refreshToken })).status).toBe(401);
    expect((await tdb.owner.query('select 1 from staff_devices where user_id = $1', [c.body.id])).rowCount).toBe(0);
    // The new one works as the first did: he has to choose his own.
    await activeStaffSession('cash@mail.com', r.body.initialPassword);
    const log = await tdb.owner.query("select actor_id, entity_id, data from audit_log where action = 'staff.password_reset'");
    expect(log.rows).toEqual([{ actor_id: owner.user.id, entity_id: c.body.id, data: expect.anything() }]);
    expect(JSON.stringify(log.rows)).not.toContain(r.body.initialPassword);

    // Not the owner's, not one's own, not another teacher's member.
    expect((await again(owner.user.id)).status).toBe(403);
    const other = await signup('other@mail.com');
    expect((await again(c.body.id, other.accessToken)).status).toBe(404);
  });

  describe('delegated manage_employees holder cannot escalate', () => {
    async function holder(owner: { accessToken: string }, perms = ['view_students', 'manage_employees']) {
      const c = await createStaff(owner.accessToken, { email: 'h@mail.com', displayName: 'H', role: 'cashier', permissions: perms });
      const s = await activeStaffSession('h@mail.com', c.body.initialPassword);
      return { id: c.body.id as string, ...s };
    }

    it('POST: supervisor / extra permissions 403; subset 201', async () => {
      const owner = await signup('owner@mail.com');
      const h = await holder(owner);
      const sup = await createStaff(h.accessToken, { email: 's@mail.com', displayName: 'S', role: 'supervisor' });
      expect(sup.status).toBe(403);
      expect(sup.body.error.code).toBe('forbidden');
      const extra = await createStaff(h.accessToken, { email: 's@mail.com', displayName: 'S', role: 'cashier', permissions: ['view_students', 'view_reports'] });
      expect(extra.status).toBe(403);
      const none = await tdb.owner.query("select 1 from staff_users where email='s@mail.com'");
      expect(none.rowCount).toBe(0);
      const ok = await createStaff(h.accessToken, { email: 's@mail.com', displayName: 'S', role: 'cashier', permissions: ['view_students'] });
      expect(ok.status).toBe(201);
    });

    it('PATCH: granting beyond own 403; touching a more-powerful target 403; self-edit 403', async () => {
      const owner = await signup('owner@mail.com');
      const h = await holder(owner);
      const low = await createStaff(owner.accessToken, { email: 'l@mail.com', displayName: 'L', role: 'cashier', permissions: ['view_students'] });
      const grant = await http().patch(`/staff/${low.body.id}`).set(bearer(h.accessToken)).send({ permissions: ['view_students', 'view_reports'] });
      expect(grant.status).toBe(403);
      const ok = await http().patch(`/staff/${low.body.id}`).set(bearer(h.accessToken)).send({ permissions: [] });
      expect(ok.status).toBe(200);
      const strong = await createStaff(owner.accessToken, { email: 'st@mail.com', displayName: 'St', role: 'supervisor' });
      for (const body of [{ status: 'disabled' }, { role: 'assistant' }, { permissions: ['view_students'] }]) {
        const r = await http().patch(`/staff/${strong.body.id}`).set(bearer(h.accessToken)).send(body);
        expect(r.status).toBe(403);
      }
      const still = await tdb.owner.query('select status, role from memberships where user_id=$1', [strong.body.id]);
      expect(still.rows[0]).toEqual({ status: 'active', role: 'supervisor' });
      const self = await http().patch(`/staff/${h.id}`).set(bearer(h.accessToken)).send({ permissions: ['view_students'] });
      expect(self.status).toBe(403);
      expect(self.body.error.code).toBe('forbidden');
      // A new password would be a way into the account of somebody who may do more.
      for (const id of [strong.body.id, h.id]) expect((await http().post(`/staff/${id}/password`).set(bearer(h.accessToken))).status).toBe(403);
      expect((await http().post(`/staff/${low.body.id}/password`).set(bearer(h.accessToken))).status).toBe(200);
    });

    it('owner revoking manage_employees takes effect on the very next request', async () => {
      const owner = await signup('owner@mail.com');
      const h = await holder(owner);
      expect((await http().get('/staff').set(bearer(h.accessToken))).status).toBe(200);
      await http().patch(`/staff/${h.id}`).set(bearer(owner.accessToken)).send({ permissions: ['view_students'] });
      const r = await http().get('/staff').set(bearer(h.accessToken));
      expect(r.status).toBe(403);
      expect(r.body.error.code).toBe('forbidden');
    });
  });
});
