import { randomUUID } from 'node:crypto';
import type { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

const TOKEN = 'e2e-admin-token-'.padEnd(40, 'x');

/** Written, owner-run (needs Postgres + Redis). */
describe('admin API', () => {
  let db: TestDb;
  let app: INestApplication;
  let open: INestApplication;

  beforeAll(async () => {
    db = await createTestDb();
    ({ app } = await createTestApp(db, { env: { BILLING_GATEWAY: 'fake', ADMIN_API_TOKEN: TOKEN } }));
    ({ app: open } = await createTestApp(db, { env: { BILLING_GATEWAY: 'fake' } }));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await open?.close();
    await db?.destroy();
  }, 120_000);

  const auth = { Authorization: `Bearer ${TOKEN}` };
  const signup = async () => (await request(app.getHttpServer()).post('/auth/signup').send({ email: `a-${randomUUID()}@x.com`, password: 'password123', displayName: 'Owner', teacherName: 'Teacher', acceptTerms: true }).expect(201)).body.tenant.id as string;

  it('401 without or with a wrong token; with ADMIN_API_TOKEN unset every admin route is 401 (never open)', async () => {
    await request(app.getHttpServer()).get('/admin/billing/tenants').expect(401);
    await request(app.getHttpServer()).get('/admin/billing/tenants').set('Authorization', 'Bearer nope').expect(401);
    await request(open.getHttpServer()).get('/admin/billing/tenants').set('Authorization', 'Bearer ').expect(401);
    await request(open.getHttpServer()).get('/admin/metrics/mrr').set(auth).expect(401);
  });

  it('lists tenants, shows a detail without secrets, and filters', async () => {
    const t = await signup();
    const list = await request(app.getHttpServer()).get('/admin/billing/tenants').query({ state: 'trial', plan: 'pro' }).set(auth).expect(200);
    const row = list.body.tenants.find((x: { id: string }) => x.id === t);
    expect(row).toMatchObject({ activeStudents: 0, assistants: 0, mrrContributionPiasters: '0', overLimit: false });
    expect(row).toHaveProperty('lastActivityAt');
    const d = await request(app.getHttpServer()).get(`/admin/billing/tenants/${t}`).set(auth).expect(200);
    expect(d.body.subscription.status).toBe('trial');
    expect(JSON.stringify(d.body)).not.toMatch(/provider_token|fingerprint|raw/);
    await request(app.getHttpServer()).get(`/admin/billing/tenants/${randomUUID()}`).set(auth).expect(404);
  });

  it('extend-trial, grant-months, suspend and restore write audit rows with the reason', async () => {
    const t = await signup();
    await request(app.getHttpServer()).post(`/admin/tenants/${t}/extend-trial`).set(auth).send({ days: 0, reason: 'x' }).expect(400);
    await request(app.getHttpServer()).post(`/admin/tenants/${t}/extend-trial`).set(auth).send({ days: 3 }).expect(400);
    await request(app.getHttpServer()).post(`/admin/tenants/${t}/suspend`).set(auth).send({}).expect(400);
    await request(app.getHttpServer()).post(`/admin/tenants/${t}/extend-trial`).set(auth).send({ days: 7, reason: 'promo' }).expect(200);
    await request(app.getHttpServer()).post(`/admin/tenants/${t}/grant-months`).set(auth).send({ months: 1 }).expect(400);
    await request(app.getHttpServer()).post(`/admin/tenants/${t}/grant-months`).set(auth).send({ months: 1, reason: 'beta' }).expect(200);
    await request(app.getHttpServer()).post(`/admin/tenants/${t}/suspend`).set(auth).send({ reason: 'abuse' }).expect(200);
    await request(app.getHttpServer()).post(`/admin/tenants/${t}/restore`).set(auth).send({ reason: 'resolved' }).expect(200);
    const { rows } = await db.owner.query(`select action, data->>'reason' as reason, actor_type from audit_log where tenant_id = $1 and action like 'admin.%' order by at`, [t]);
    expect(rows.map((r) => r.action)).toEqual(['admin.trial_extended', 'admin.months_granted', 'admin.tenant_suspended', 'admin.tenant_restored']);
    expect(rows[0]).toMatchObject({ reason: 'promo', actor_type: 'admin' });
  });

  it('metrics endpoints answer', async () => {
    const mrr = await request(app.getHttpServer()).get('/admin/metrics/mrr').set(auth).expect(200);
    expect(mrr.body).toHaveProperty('mrrPiasters');
    const f = await request(app.getHttpServer()).get('/admin/metrics/funnel').set(auth).expect(200);
    expect(f.body.milestones).toHaveLength(6);
  });

  it('reconcile: a non-pending payment is a no-op; a stuck charge: payment resolves once with an explicit success', async () => {
    const t = await signup();
    const sub = await db.owner.query('select id from subscriptions where tenant_id = $1', [t]);
    const mk = async (status: string, orderId: string | null) => {
      const id = randomUUID();
      await db.owner.query(
        `insert into billing_payments(id, tenant_id, subscription_id, kind, plan_code, interval, amount_egp, status, provider_order_id) values ($1,$2,$3,'initial','basic','month','199.00',$4,$5)`,
        [id, t, sub.rows[0].id, status, orderId],
      );
      return id;
    };
    const done = await mk('failed', null);
    expect((await request(app.getHttpServer()).post(`/admin/billing/payments/${done}/reconcile`).set(auth).send({ reason: 'check' }).expect(200)).body.outcome).toBe('noop');
    const stuck = await mk('pending', 'charge:x');
    await request(app.getHttpServer()).post(`/admin/billing/payments/${stuck}/reconcile`).set(auth).send({ resolution: 'success' }).expect(400);
    const r = await request(app.getHttpServer()).post(`/admin/billing/payments/${stuck}/reconcile`).set(auth).send({ resolution: 'success', reason: 'bank statement' }).expect(200);
    expect(r.body).toMatchObject({ outcome: 'applied', paymentStatus: 'success' });
    expect((await request(app.getHttpServer()).post(`/admin/billing/payments/${stuck}/reconcile`).set(auth).send({ reason: 'check' }).expect(200)).body.outcome).toBe('noop');
    const s = await db.owner.query('select status from subscriptions where tenant_id = $1', [t]);
    expect(s.rows[0].status).toBe('active');
  });

  it('referral resolve: only held_fraud, once', async () => {
    const a = await signup();
    const b = await signup();
    const id = randomUUID();
    await db.owner.query(`insert into referral_rewards(id, referrer_tenant_id, referred_tenant_id, source, status) values ($1,$2,$3,'teacher','held_fraud')`, [id, a, b]);
    await request(app.getHttpServer()).post(`/admin/referrals/${id}/resolve`).set(auth).send({ decision: 'grant' }).expect(400);
    await request(app.getHttpServer()).post(`/admin/referrals/${id}/resolve`).set(auth).send({ decision: 'grant', reason: 'verified' }).expect(200);
    await request(app.getHttpServer()).post(`/admin/referrals/${id}/resolve`).set(auth).send({ decision: 'grant', reason: 'again' }).expect(409);
    const list = await request(app.getHttpServer()).get('/admin/referrals').query({ status: 'granted' }).set(auth).expect(200);
    expect(list.body.referrals.some((r: { id: string }) => r.id === id)).toBe(true);
  });
});
