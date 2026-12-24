import { randomBytes, randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { sign } from 'jsonwebtoken';
import { Pool } from 'pg';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { signupTeacher } from '../support/sync';

const TENANT_KEYS = ['id', 'slug', 'displayName', 'status', 'createdAt', 'ownerEmail', 'staffCount', 'activeStudents', 'lastActivityAt'].sort();

describe('platform admin tenants (/admin/stats, /admin/tenants*)', () => {
  let tdb: TestDb;
  let app: INestApplication;
  const env = loadEnv();

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb, { trustProxy: 1 }));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
  });

  const http = () => request(app.getHttpServer());
  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });

  /** An active admin row, a live session and a valid admin access token (as AdminAuthService signs it). */
  async function adminToken(): Promise<{ id: string; token: string }> {
    const id = randomUUID();
    const sid = randomUUID();
    await tdb.owner.query(
      "insert into platform_admins(id, email, password_hash, totp_secret_enc) values ($1, $2, 'x', '\\x00')",
      [id, `${id}@admin.test`],
    );
    await tdb.owner.query(
      "insert into platform_admin_sessions(id, admin_id, token_hash, absolute_expires_at) values ($1, $2, $3, now() + interval '12 hours')",
      [sid, id, randomBytes(32)],
    );
    return { id, token: sign({ sub: id, sid, typ: 'admin' }, env.ADMIN_JWT_SECRET, { algorithm: 'HS256', expiresIn: 600 }) };
  }

  let ipN = 0;
  async function teacher(email: string, slug: string, displayName: string) {
    const t = await signupTeacher(app, email, { 'X-Forwarded-For': `10.77.0.${++ipN}` });
    await tdb.owner.query('update tenants set slug = $1, display_name = $2 where id = $3', [slug, displayName, t.tenantId]);
    return t;
  }
  const student = (tenantId: string, status = 'active', deleted = false) =>
    tdb.owner.query(
      `insert into students(id, tenant_id, name, card_code, status, deleted_at) values ($1, $2, 'Pupil Name', $3, $4, ${deleted ? 'now()' : 'null'})`,
      [randomUUID(), tenantId, randomUUID().slice(0, 8), status],
    );

  /** A: mr-sami (3 active, 1 inactive, 1 deleted), B: ms-nour (1 active, suspended later), C: mr-omar (trial, none). */
  async function seed() {
    const a = await teacher('sami@mail.com', 'mr-sami', 'Mr Sami');
    const b = await teacher('nour@mail.com', 'ms-nour', 'Ms Nour');
    const c = await teacher('omar@mail.com', 'mr-omar', 'Mr Omar');
    for (let i = 0; i < 3; i++) await student(a.tenantId);
    await student(a.tenantId, 'inactive');
    await student(a.tenantId, 'active', true);
    await student(b.tenantId);
    // A and B are paying teachers with 20 days of their period left: the subscription row says so too
    // (tenants.status only mirrors it, and suspend/restore go through the subscription).
    await tdb.owner.query("update tenants set status = 'active' where id = any($1)", [[a.tenantId, b.tenantId]]);
    await tdb.owner.query(
      "update subscriptions set status = 'active', current_period_start = now() - interval '10 days', current_period_end = now() + interval '20 days' where tenant_id = any($1)",
      [[a.tenantId, b.tenantId]],
    );
    return { a, b, c };
  }

  it('GET /admin/tenants: q search, camelCase items, page size and status validation', async () => {
    const { token } = await adminToken();
    const { a } = await seed();

    const r = await http().get('/admin/tenants?q=sami').set(bearer(token));
    expect(r.status).toBe(200);
    expect(r.body.total).toBe(1);
    expect(r.body.page).toBe(1);
    expect(r.body.items).toHaveLength(1);
    const item = r.body.items[0];
    expect(Object.keys(item).sort()).toEqual(TENANT_KEYS);
    expect(item).toMatchObject({
      id: a.tenantId,
      slug: 'mr-sami',
      displayName: 'Mr Sami',
      status: 'active',
      ownerEmail: 'sami@mail.com',
      staffCount: 1,
      activeStudents: 3,
    });
    // auth.signup was audited for the tenant.
    expect(typeof item.lastActivityAt).toBe('string');

    // Owner email match, case-insensitive; LIKE wildcards are literal.
    expect((await http().get('/admin/tenants?q=NOUR@MAIL').set(bearer(token))).body.total).toBe(1);
    expect((await http().get('/admin/tenants?q=%25').set(bearer(token))).body.total).toBe(0);
    expect((await http().get('/admin/tenants?q=mr_').set(bearer(token))).body.total).toBe(0);

    const all = await http().get('/admin/tenants').set(bearer(token));
    expect(all.body.total).toBe(3);
    expect(all.body.items).toHaveLength(3);
    expect((await http().get('/admin/tenants?status=trial').set(bearer(token))).body.items.map((x: { slug: string }) => x.slug)).toEqual(['mr-omar']);
    const beyond = await http().get('/admin/tenants?page=2').set(bearer(token));
    expect([beyond.status, beyond.body.items, beyond.body.total, beyond.body.page]).toEqual([200, [], 3, 2]);

    for (const q of ['status=bogus', 'page=0', 'page=x', 'extra=1']) {
      const bad = await http().get(`/admin/tenants?${q}`).set(bearer(token));
      expect([q, bad.status, bad.body.error?.code]).toEqual([q, 400, 'validation_failed']);
    }
  });

  it('finds a teacher by the number he writes from, and by his name however its letters are written', async () => {
    const { token } = await adminToken();
    const { a, b } = await seed();
    await tdb.owner.query("update tenants set display_name = 'أحمد عطية' where id = $1", [a.tenantId]);
    await tdb.owner.query("update staff_users set phone = '01012345678' where id = $1", [a.userId]);
    await tdb.owner.query("update teacher_profiles set contact_phone = '01512345678' where tenant_id = $1", [b.tenantId]);
    const find = async (q: string) =>
      (await http().get('/admin/tenants').query({ q }).set(bearer(token))).body.items.map((x: { id: string }) => x.id);
    expect(await find('احمد عطيه')).toEqual([a.tenantId]);
    expect(await find('+20 101 234 5678')).toEqual([a.tenantId]);
    expect(await find('2345')).toEqual([b.tenantId, a.tenantId]);
    expect(await find('٠١٥١٢٣٤٥٦٧٨')).toEqual([b.tenantId]);
  });

  it('the last activity is what the teacher did: a class taken counts, the server and the admin do not', async () => {
    const { token } = await adminToken();
    const { a } = await seed();
    const last = async () => (await http().get(`/admin/tenants/${a.tenantId}`).set(bearer(token))).body.lastActivityAt as string;
    const [longAgo, lately] = [20, 2].map((n) => new Date(Date.now() - n * 86_400_000).toISOString());
    await tdb.owner.query('update audit_log set at = $2 where tenant_id = $1', [a.tenantId, longAgo]);
    expect(await last()).toBe(longAgo);
    // Attendance leaves no line in the log: only the command that reached the server says he was here.
    await tdb.owner.query(
      `insert into sync_commands(tenant_id, command_id, type, payload_hash, actor_id, client_ts, received_at, status, result)
       values ($1, $2, 'attendance.record', '\\x00', $3, now(), $4, 'applied', '{}')`,
      [a.tenantId, randomUUID(), a.userId, lately],
    );
    for (const [actor, action] of [['system', 'invoice.generated'], ['admin', 'admin.trial_extended']]) {
      await tdb.owner.query("insert into audit_log(id, tenant_id, actor_type, action, entity, data) values ($1, $2, $3, $4, 'tenant', '{}')", [randomUUID(), a.tenantId, actor, action]);
    }
    expect(await last()).toBe(lately);
    const row = (await http().get('/admin/tenants?q=mr-sami').set(bearer(token))).body.items[0];
    expect(row.lastActivityAt).toBe(await last());
  });

  it('GET /admin/tenants/:id: detail with staff and counts; 404 for unknown or non-uuid ids', async () => {
    const { token } = await adminToken();
    const { a } = await seed();
    await tdb.owner.query(
      "insert into groups(id, tenant_id, name, subject, stage, grade_year) values ($1, $2, 'G1', 'Math', 'secondary', '1st_secondary'), ($3, $2, 'G2', 'Math', 'secondary', '1st_secondary')",
      [randomUUID(), a.tenantId, randomUUID()],
    );
    await tdb.owner.query("update groups set status = 'archived' where name = 'G2'");
    await tdb.owner.query(
      "insert into pending_registrations(id, tenant_id, name, name_norm, grade_year, parent_phone, area_name) values ($1, $2, 'Student One', 'student one', '1st_secondary', '01012345678', 'Nasr')",
      [randomUUID(), a.tenantId],
    );

    const r = await http().get(`/admin/tenants/${a.tenantId}`).set(bearer(token));
    expect(r.status).toBe(200);
    expect(Object.keys(r.body).sort()).toEqual(
      [...TENANT_KEYS, 'honorific', 'ownerPhone', 'contactedAt', 'steps', 'reached', 'groupsActive', 'studentsTotal', 'familyDevices', 'pendingRegistrations', 'staff'].sort(),
    );
    expect(r.body).toMatchObject({
      id: a.tenantId,
      activeStudents: 3,
      studentsTotal: 4,
      groupsActive: 1,
      familyDevices: 0,
      pendingRegistrations: 1,
      staff: [{ email: 'sami@mail.com', role: 'owner', status: 'active' }],
    });
    // No student PII and no money in the detail.
    expect(JSON.stringify(r.body)).not.toMatch(/Pupil|Student One|0101234|Nasr|price|amount/);

    expect((await http().get(`/admin/tenants/${randomUUID()}`).set(bearer(token))).status).toBe(404);
    expect((await http().get('/admin/tenants/not-a-uuid').set(bearer(token))).status).toBe(404);
  });

  it('GET /admin/newcomers: who signed up this month and stopped halfway, where, and the number to write to', async () => {
    const { token } = await adminToken();
    const signup = async (email: string, phone?: string) =>
      (
        await http()
          .post('/auth/signup')
          .set({ 'X-Forwarded-For': `10.78.0.${++ipN}` })
          .send({ email, password: 'secret123', displayName: 'Owner', teacherName: 'مستر سامي', acceptTerms: true, phone })
          .expect(201)
      ).body as { accessToken: string; tenant: { id: string } };
    const stuck = await signup('stuck@mail.com', '+20 101 234 5678');
    const quiet = await signup('quiet@mail.com');
    const done = await signup('done@mail.com', '');
    const old = await signup('old@mail.com');
    await tdb.owner.query("update tenants set created_at = now() - interval '31 days' where id = $1", [old.tenant.id]);
    const reach = (id: string, ...keys: string[]) =>
      Promise.all(keys.map((k) => tdb.owner.query('insert into onboarding_milestones(tenant_id, key, reached_at) values ($1, $2, now())', [id, k])));
    await reach(stuck.tenant.id, 'students_added', 'group_created');
    // A redeemed family code means the codes were sent.
    await reach(done.tenant.id, 'group_created', 'students_added', 'attendance_taken', 'invoices_issued', 'family_code_redeemed');
    // The number on his page is used only when he gave none of his own.
    await tdb.owner.query("update teacher_profiles set contact_phone = '01512345678' where tenant_id = any($1)", [[quiet.tenant.id, stuck.tenant.id]]);

    const r = await http().get('/admin/newcomers').set(bearer(token));
    expect(r.status).toBe(200);
    expect(r.body.steps).toEqual(['group_created', 'students_added', 'attendance_taken', 'invoices_issued', 'family_code_shared']);
    expect(r.body.items.map((x: { ownerEmail: string }) => x.ownerEmail)).toEqual(['quiet@mail.com', 'stuck@mail.com']);
    expect(r.body.items[0]).toMatchObject({ ownerPhone: '01512345678', reached: [], contactedAt: null });
    expect(r.body.items[1]).toMatchObject({ id: stuck.tenant.id, displayName: 'سامي', honorific: 'mister', ownerPhone: '01012345678', reached: ['group_created', 'students_added'] });

    const detail = await http().get(`/admin/tenants/${stuck.tenant.id}`).set(bearer(token));
    expect(detail.body).toMatchObject({ ownerPhone: '01012345678', reached: ['group_created', 'students_added'] });

    // The admin wrote to him: both places say when, and it is not taken for something the teacher did.
    const before = detail.body.lastActivityAt;
    const said = await http().post(`/admin/tenants/${stuck.tenant.id}/contacted`).set(bearer(token)).send({});
    expect(said.status).toBe(200);
    const after = (await http().get('/admin/newcomers').set(bearer(token))).body.items[1];
    expect(Math.abs(Date.parse(after.contactedAt) - Date.parse(said.body.contactedAt))).toBeLessThan(5000);
    expect(after.lastActivityAt).toBe(before);
    expect((await http().get(`/admin/tenants/${stuck.tenant.id}`).set(bearer(token))).body.contactedAt).toBe(after.contactedAt);
    expect((await http().post(`/admin/tenants/${randomUUID()}/contacted`).set(bearer(token)).send({})).status).toBe(404);
    expect((await http().post(`/admin/tenants/${stuck.tenant.id}/contacted`).send({})).status).toBe(401);

    expect((await http().get('/admin/newcomers')).status).toBe(401);
    expect((await http().get('/admin/newcomers?x=1').set(bearer(token))).status).toBe(400);
    const bad = await http().post('/auth/signup').set({ 'X-Forwarded-For': `10.78.0.${++ipN}` }).send({ email: 'x@mail.com', password: 'secret123', displayName: 'Owner', teacherName: 'T', acceptTerms: true, phone: '12' });
    expect([bad.status, bad.body.error.code]).toEqual([400, 'validation_failed']);
  });

  it('suspend and restore: registration closes, audited with the reason, 409 on no change', async () => {
    const admin = await adminToken();
    const { b } = await seed();
    expect((await http().get('/public/t/ms-nour/registration-form')).status).toBe(200);

    const s = await http().post(`/admin/tenants/${b.tenantId}/status`).set(bearer(admin.token)).send({ status: 'suspended', reason: 'unpaid invoices' });
    expect([s.status, s.body]).toEqual([200, { id: b.tenantId, status: 'suspended' }]);
    expect((await http().get('/public/t/ms-nour/registration-form')).status).toBe(404);
    // Data is kept.
    expect((await tdb.owner.query('select count(*)::int as n from students where tenant_id = $1', [b.tenantId])).rows[0].n).toBe(1);

    const audit = await http().get(`/admin/tenants/${b.tenantId}/audit`).set(bearer(admin.token));
    expect(audit.status).toBe(200);
    const ev = audit.body.items[0];
    expect(ev).toMatchObject({
      actorType: 'admin',
      actorId: admin.id,
      actorEmail: `${admin.id}@admin.test`,
      action: 'admin.tenant_status_changed',
      entity: 'tenant',
      entityId: b.tenantId,
      data: { before: 'active', after: 'suspended', reason: 'unpaid invoices' },
    });
    expect(Object.keys(ev).sort()).toEqual(['action', 'actorEmail', 'actorId', 'actorType', 'createdAt', 'data', 'entity', 'entityId', 'id']);

    const again = await http().post(`/admin/tenants/${b.tenantId}/status`).set(bearer(admin.token)).send({ status: 'suspended', reason: 'again' });
    expect([again.status, again.body.error.code]).toEqual([409, 'no_change']);

    const restored = await http().post(`/admin/tenants/${b.tenantId}/status`).set(bearer(admin.token)).send({ status: 'active', reason: 'paid up' });
    expect([restored.status, restored.body]).toEqual([200, { id: b.tenantId, status: 'active' }]);
    expect((await http().get(`/admin/tenants/${b.tenantId}`).set(bearer(admin.token))).body.status).toBe('active');
    expect((await http().get('/public/t/ms-nour/registration-form')).status).toBe(200);
  });

  it('lifting a suspension returns the teacher to what the subscription says: trial stays trial, a lapsed period is past_due', async () => {
    const admin = await adminToken();
    const { a, c } = await seed();
    const post = (id: string, status: string) =>
      http().post(`/admin/tenants/${id}/status`).set(bearer(admin.token)).send({ status, reason: 'checking the subscription' });
    const stored = async (id: string) =>
      (await tdb.owner.query('select t.status as tenant, s.status as sub, (select status from tenant_billing_summary where tenant_id = t.id) as summary from tenants t join subscriptions s on s.tenant_id = t.id where t.id = $1', [id])).rows[0];

    // "active" only lifts a suspension: a teacher who is not suspended is left alone (it used to turn a trial into active).
    const notSuspended = await post(c.tenantId, 'active');
    expect([notSuspended.status, notSuspended.body.error.code]).toEqual([409, 'no_change']);
    expect(await stored(c.tenantId)).toEqual({ tenant: 'trial', sub: 'trial', summary: 'trial' });

    // C is in its trial: suspended, then back to trial; the three stores move together.
    expect((await post(c.tenantId, 'suspended')).body).toEqual({ id: c.tenantId, status: 'suspended' });
    expect(await stored(c.tenantId)).toEqual({ tenant: 'suspended', sub: 'suspended', summary: 'suspended' });
    expect((await post(c.tenantId, 'active')).body).toEqual({ id: c.tenantId, status: 'trial' });
    expect(await stored(c.tenantId)).toEqual({ tenant: 'trial', sub: 'trial', summary: 'trial' });

    // A's paid period ran out while suspended: lifting the suspension starts a past_due grace period, not a free "active".
    expect((await post(a.tenantId, 'suspended')).body.status).toBe('suspended');
    await tdb.owner.query("update subscriptions set current_period_end = now() - interval '1 day' where tenant_id = $1", [a.tenantId]);
    expect((await post(a.tenantId, 'active')).body).toEqual({ id: a.tenantId, status: 'past_due' });
    expect(await stored(a.tenantId)).toEqual({ tenant: 'past_due', sub: 'past_due', summary: 'past_due' });
    const audit = await http().get(`/admin/tenants/${a.tenantId}/audit`).set(bearer(admin.token));
    expect(audit.body.items[0]).toMatchObject({ action: 'admin.tenant_status_changed', data: { before: 'suspended', after: 'past_due' } });
  });

  it('POST /admin/tenants/:id/status validates status and reason; unknown tenant is 404', async () => {
    const { token } = await adminToken();
    const { b } = await seed();
    for (const body of [
      { status: 'trial', reason: 'nope' },
      { status: 'past_due', reason: 'nope' },
      { status: 'suspended', reason: 'no' },
      { status: 'suspended', reason: 'x'.repeat(501) },
      { status: 'suspended' },
    ]) {
      const r = await http().post(`/admin/tenants/${b.tenantId}/status`).set(bearer(token)).send(body);
      expect([body, r.status, r.body.error?.code]).toEqual([body, 400, 'validation_failed']);
    }
    expect((await http().post(`/admin/tenants/${randomUUID()}/status`).set(bearer(token)).send({ status: 'suspended', reason: 'gone' })).status).toBe(404);
    expect((await tdb.owner.query('select status from tenants where id = $1', [b.tenantId])).rows[0].status).toBe('active');
  });

  it('GET /admin/tenants/:id/audit: newest first, cursor paging without gaps, tenant-scoped, limit bounds', async () => {
    const { token } = await adminToken();
    const { a, b } = await seed();
    // 5 rows sharing one timestamp (one transaction) plus 2 older ones: paging must neither skip nor repeat.
    await tdb.owner.query(
      `insert into audit_log(id, tenant_id, actor_type, actor_id, action, entity, data, at)
       select gen_random_uuid(), $1::uuid, 'staff', null::uuid, 'student.deleted', 'student', '{"n":1}'::jsonb, '2026-01-01T00:00:00.123456Z'::timestamptz
       from generate_series(1, 5)
       union all
       select gen_random_uuid(), $1::uuid, 'staff', null::uuid, 'group.deleted', 'group', '{}'::jsonb, '2025-12-31T00:00:00Z'::timestamptz
       from generate_series(1, 2)`,
      [a.tenantId],
    );
    const seen: string[] = [];
    let before: string | null | undefined;
    for (let i = 0; i < 10; i++) {
      const r = await http()
        .get(`/admin/tenants/${a.tenantId}/audit?limit=2${before ? `&before=${encodeURIComponent(before)}` : ''}`)
        .set(bearer(token));
      expect(r.status).toBe(200);
      seen.push(...r.body.items.map((x: { id: string }) => x.id));
      before = r.body.nextBefore;
      if (!before) break;
    }
    const { rows } = await tdb.owner.query('select id from audit_log where tenant_id = $1 order by at desc, id desc', [a.tenantId]);
    expect(seen).toEqual(rows.map((x) => x.id));
    // B's audit never shows A's rows.
    const other = await http().get(`/admin/tenants/${b.tenantId}/audit?limit=100`).set(bearer(token));
    expect(other.body.items.every((x: { action: string }) => x.action !== 'student.deleted')).toBe(true);
    // A plain ISO timestamp also works as a cursor.
    const iso = await http().get(`/admin/tenants/${a.tenantId}/audit?before=2026-01-01T00:00:00Z`).set(bearer(token));
    expect(iso.body.items.map((x: { action: string }) => x.action)).toEqual(['group.deleted', 'group.deleted']);
    expect(iso.body.nextBefore).toBeNull();

    for (const q of ['limit=0', 'limit=101', 'before=yesterday', 'before=2026-01-01T00:00:00Z~nope']) {
      const bad = await http().get(`/admin/tenants/${a.tenantId}/audit?${q}`).set(bearer(token));
      expect([q, bad.status]).toEqual([q, 400]);
    }
    expect((await http().get(`/admin/tenants/${randomUUID()}/audit`).set(bearer(token))).status).toBe(404);
  });

  it('the audit viewer redacts secret-looking keys in data', async () => {
    const { token } = await adminToken();
    const { a } = await seed();
    await tdb.owner.query(
      `insert into audit_log(id, tenant_id, actor_type, action, entity, data)
       values ($1, $2, 'system', 'retention.pruned', 'retention', '{"refreshToken":"t","nested":{"password":"p","codeHash":"h","ok":1,"list":[{"correctOptions":[1],"acceptedAnswers":["x"],"n":2}]}}')`,
      [randomUUID(), a.tenantId],
    );
    const r = await http().get(`/admin/tenants/${a.tenantId}/audit?limit=1`).set(bearer(token));
    expect(r.body.items[0].data).toEqual({ refreshToken: '[redacted]', nested: { password: '[redacted]', codeHash: '[redacted]', ok: 1, list: [{ correctOptions: '[redacted]', acceptedAnswers: '[redacted]', n: 2 }] } });
  });

  it('GET /admin/stats counts match the seed; staff tokens and no token are 401', async () => {
    const { token } = await adminToken();
    const { a } = await seed();
    await tdb.owner.query("update tenants set created_at = now() - interval '10 days' where slug = 'mr-omar'");
    await tdb.owner.query("update tenants set created_at = now() - interval '40 days' where slug = 'ms-nour'");
    const r = await http().get('/admin/stats').set(bearer(token));
    expect(r.status).toBe(200);
    expect(r.body).toEqual({
      tenantsByStatus: { trial: 1, active: 2, past_due: 0, suspended: 0, cancelled: 0 },
      signups7d: 1,
      signups30d: 2,
      activeStudentsTotal: 4,
    });
    for (const path of ['/admin/stats', '/admin/tenants', `/admin/tenants/${a.tenantId}`, `/admin/tenants/${a.tenantId}/audit`]) {
      const staff = await http().get(path).set(bearer(a.accessToken));
      expect([path, staff.status]).toEqual([path, 401]);
      expect([path, (await http().get(path)).status]).toEqual([path, 401]);
    }
    const post = await http().post(`/admin/tenants/${a.tenantId}/status`).set(bearer(a.accessToken)).send({ status: 'suspended', reason: 'nope' });
    expect(post.status).toBe(401);
  });

  it('SQL: mudarris_app may execute admin_list_tenants; a role without the grant gets permission denied', async () => {
    await seed();
    const viaApp = await tdb.app.query("select slug, active_students, total_count from admin_list_tenants('sami', null, 25, 0)");
    expect(viaApp.rows).toEqual([{ slug: 'mr-sami', active_students: 3, total_count: '1' }]);
    // The app role still sees no tenant rows directly (RLS untouched).
    expect((await tdb.app.query('select count(*)::int as n from students')).rows[0].n).toBe(0);

    const role = `t7_nogrant_${randomUUID().slice(0, 8)}`;
    const password = randomUUID();
    await tdb.owner.query(`create role ${role} login password '${password}'`);
    const url = new URL(tdb.ownerUrl);
    url.username = role;
    url.password = password;
    const pool = new Pool({ connectionString: url.toString(), max: 1 });
    try {
      await tdb.owner.query(`grant connect on database ${url.pathname.slice(1)} to ${role}; grant usage on schema public to ${role}`);
      for (const q of ["select * from admin_list_tenants('', null, 25, 0)", `select * from admin_tenant_detail('${randomUUID()}')`, 'select * from admin_platform_stats()']) {
        await expect(pool.query(q)).rejects.toMatchObject({ code: '42501' });
      }
    } finally {
      await pool.end();
      await tdb.owner.query(`revoke all on schema public from ${role}; revoke all on database ${url.pathname.slice(1)} from ${role}; drop role ${role}`);
    }
  });

  it('POST /admin/tenants/:id/password-link: the owner gets in with a new password; one use, 24 hours, audited, never logged', async () => {
    const { id: adminId, token } = await adminToken();
    const { a, b } = await seed();
    const link = (tenantId: string) => http().post(`/admin/tenants/${tenantId}/password-link`).set(bearer(token)).send({});
    const login = (email: string, password: string) => http().post('/auth/login').send({ email, password, deviceName: 'test' });

    const first = await link(a.tenantId).expect(200);
    const res = await link(a.tenantId).expect(200);
    expect(res.headers['cache-control']).toBe('no-store');
    expect(res.body.email).toBe('sami@mail.com');
    expect(res.body.link).toMatch(/^https?:\/\/[^#]+\/reset-password#token=[A-Za-z0-9_-]{43}$/);
    const hours = (Date.parse(res.body.expiresAt) - Date.now()) / 3_600_000;
    expect(hours).toBeGreaterThan(23.9);
    expect(hours).toBeLessThanOrEqual(24);

    const confirm = (l: string) => http().post('/auth/password-reset/confirm').send({ token: l.split('#token=')[1], newPassword: 'New-pass-2026' });
    // Only the newest link works, and once.
    await confirm(first.body.link).expect(400);
    await confirm(res.body.link).expect(204);
    await confirm(res.body.link).expect(400);
    await login('sami@mail.com', 'New-pass-2026').expect(200);
    // Nobody else's password moved.
    expect((await login('nour@mail.com', 'New-pass-2026')).status).toBe(401);

    const log = await tdb.owner.query("select actor_type, actor_id, tenant_id, data from audit_log where action = 'admin.password_link_issued'");
    expect(log.rows).toHaveLength(2);
    expect(log.rows[0]).toMatchObject({ actor_type: 'admin', actor_id: adminId, tenant_id: a.tenantId });
    expect(JSON.stringify(log.rows)).not.toContain(res.body.link.split('#token=')[1]);

    await http().post(`/admin/tenants/${b.tenantId}/password-link`).set(bearer(b.accessToken)).send({}).expect(401);
    await link(randomUUID()).expect(404);
    await http().post(`/admin/tenants/${a.tenantId}/password-link`).set(bearer(token)).send({ email: 'x@y.z' }).expect(400);
  });
});
