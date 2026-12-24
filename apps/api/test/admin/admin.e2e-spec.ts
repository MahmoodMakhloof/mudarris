import { randomBytes, randomUUID } from 'node:crypto';
import type { INestApplication } from '@nestjs/common';
import { sign } from 'jsonwebtoken';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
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
    ({ app } = await createTestApp(db, { trustProxy: 1, env: { BILLING_GATEWAY: 'fake', ADMIN_API_TOKEN: TOKEN } }));
    // No shared token, and payments closed: what production runs until Paymob is ready.
    ({ app: open } = await createTestApp(db, { env: { BILLING_GATEWAY: 'off' } }));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await open?.close();
    await db?.destroy();
  }, 120_000);

  const auth = { Authorization: `Bearer ${TOKEN}` };
  // Each sign-up from its own address: the sign-up limit is per IP.
  let ipN = 0;
  const signup = async () => (await request(app.getHttpServer()).post('/auth/signup').set('X-Forwarded-For', `10.78.0.${++ipN}`).send({ email: `a-${randomUUID()}@x.com`, password: 'password123', displayName: 'Owner', teacherName: 'Teacher', acceptTerms: true }).expect(201)).body.tenant.id as string;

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
    expect(row).toMatchObject({ planName: 'محترف', activeStudents: 0, assistants: 0, mrrContributionPiasters: '0', overLimit: false });
    expect(row).toHaveProperty('lastActivityAt');
    const d = await request(app.getHttpServer()).get(`/admin/billing/tenants/${t}`).set(auth).expect(200);
    expect(d.body.subscription).toMatchObject({ status: 'trial', planCode: 'pro', planName: 'محترف', limits: { maxStudents: 400, maxAssistants: 5 } });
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

  describe('as a signed-in admin (the admin pages)', () => {
    let admin: { id: string; bearer: { Authorization: string } };
    beforeAll(async () => {
      const id = randomUUID();
      const sid = randomUUID();
      await db.owner.query("insert into platform_admins(id, email, password_hash, totp_secret_enc) values ($1, $2, 'x', '\\x00')", [id, `${id}@admin.test`]);
      await db.owner.query("insert into platform_admin_sessions(id, admin_id, token_hash, absolute_expires_at) values ($1, $2, $3, now() + interval '12 hours')", [sid, id, randomBytes(32)]);
      admin = { id, bearer: { Authorization: `Bearer ${sign({ sub: id, sid, typ: 'admin' }, loadEnv().ADMIN_JWT_SECRET, { algorithm: 'HS256', expiresIn: 600 })}` } };
    });
    const post = (path: string, body: object) => request(open.getHttpServer()).post(path).set(admin.bearer).send(body);
    const get = (path: string) => request(open.getHttpServer()).get(path).set(admin.bearer);
    const actors = async (tenantId: string) =>
      (await db.owner.query(`select action, actor_id, data from audit_log where tenant_id = $1 and action like 'admin.%' order by at`, [tenantId])).rows;

    it('needs no shared token; a teacher\'s own token is refused', async () => {
      const s = await request(app.getHttpServer()).post('/auth/signup').set('X-Forwarded-For', `10.78.0.${++ipN}`).send({ email: `a-${randomUUID()}@x.com`, password: 'password123', displayName: 'Owner', teacherName: 'Teacher', acceptTerms: true });
      for (const path of ['/admin/plans', '/admin/billing/settings', '/admin/billing/due', '/admin/billing/payments', '/admin/metrics/mrr', '/admin/referrals']) {
        expect([path, (await get(path)).status]).toEqual([path, 200]);
        expect([path, (await request(open.getHttpServer()).get(path).set('Authorization', `Bearer ${s.body.accessToken}`)).status]).toEqual([path, 401]);
        expect([path, (await request(open.getHttpServer()).get(path)).status]).toEqual([path, 401]);
      }
      expect((await get('/admin/billing/settings')).body).toMatchObject({ paymentsOpen: false });
      expect((await request(app.getHttpServer()).get('/admin/billing/settings').set(admin.bearer)).body).toMatchObject({ paymentsOpen: true });
    });

    it('audits the change under that admin, and names them in the teacher\'s log', async () => {
      const t = await signup();
      await post(`/admin/tenants/${t}/extend-trial`, { days: 5, reason: 'asked' }).expect(200);
      await post(`/admin/tenants/${t}/grant-months`, { months: 1, reason: 'beta' }).expect(200);
      expect((await actors(t)).map((r) => [r.action, r.actor_id])).toEqual([['admin.trial_extended', admin.id], ['admin.months_granted', admin.id]]);
      const log = await get(`/admin/tenants/${t}/audit`).expect(200);
      expect(log.body.items[0]).toMatchObject({ action: 'admin.months_granted', actorEmail: `${admin.id}@admin.test` });
    });

    it('records a cash payment while online payments are closed: active, paid once, however often it is sent', async () => {
      const t = await signup();
      const body = { paymentId: randomUUID(), planCode: 'pro', interval: 'month', method: 'cash', reason: 'paid at the center' };
      const first = await post(`/admin/tenants/${t}/record-payment`, body).expect(200);
      expect(first.body).toMatchObject({ outcome: 'recorded', paymentId: body.paymentId, amountEgp: '399.00', status: 'active' });
      const end = new Date(first.body.currentPeriodEnd).getTime();
      expect((end - Date.now()) / 86_400_000).toBeGreaterThan(27);

      const again = await post(`/admin/tenants/${t}/record-payment`, body).expect(200);
      expect(again.body).toMatchObject({ outcome: 'noop', status: 'active', currentPeriodEnd: first.body.currentPeriodEnd });
      // The same id for a different sale is a mistake, not a retry.
      expect((await post(`/admin/tenants/${t}/record-payment`, { ...body, interval: 'year' })).body.error.code).toBe('conflict');
      expect((await post(`/admin/tenants/${await signup()}/record-payment`, body)).body.error.code).toBe('conflict');

      const stored = await db.owner.query(
        `select t.status as tenant, s.status as sub, s.payment_method, b.status as summary, (select count(*)::int from billing_payments where tenant_id = t.id) as payments
         from tenants t join subscriptions s on s.tenant_id = t.id join tenant_billing_summary b on b.tenant_id = t.id where t.id = $1`, [t]);
      expect(stored.rows[0]).toEqual({ tenant: 'active', sub: 'active', payment_method: 'cash', summary: 'active', payments: 1 });
      expect(await actors(t)).toMatchObject([{ action: 'admin.payment_recorded', actor_id: admin.id, data: { reason: 'paid at the center', method: 'cash', amountEgp: '399.00', planCode: 'pro' } }]);
      const pays = await get(`/admin/billing/payments?tenantId=${t}`).expect(200);
      expect(pays.body.payments).toMatchObject([{ id: body.paymentId, status: 'success', method: 'cash', amountEgp: '399.00', planName: 'محترف' }]);
    });

    it('a second month extends the paid period; a lower plan inside it is refused', async () => {
      const t = await signup();
      const pay = (o: object) => post(`/admin/tenants/${t}/record-payment`, { paymentId: randomUUID(), planCode: 'pro', interval: 'month', method: 'bank_transfer', reason: 'transfer', ...o });
      const one = await pay({}).expect(200);
      const two = await pay({}).expect(200);
      expect((new Date(two.body.currentPeriodEnd).getTime() - new Date(one.body.currentPeriodEnd).getTime()) / 86_400_000).toBeGreaterThan(27);
      expect((await pay({ planCode: 'basic' })).body.error.code).toBe('plan_change_not_allowed');
      expect((await pay({ method: 'card' })).status).toBe(400);
      expect((await pay({ amount: 1 })).status).toBe(400);
      expect((await pay({ reason: ' ' })).status).toBe(400);
      expect((await post(`/admin/tenants/${randomUUID()}/record-payment`, { paymentId: randomUUID(), planCode: 'pro', interval: 'month', method: 'cash', reason: 'gone' })).status).toBe(404);
    });

    it('lists the trials and paid periods that are over or nearly over, soonest first', async () => {
      const [ended, soon, later, paid] = [await signup(), await signup(), await signup(), await signup()];
      const set = (t: string, sql: string) => db.owner.query(`update subscriptions set ${sql} where tenant_id = $1`, [t]);
      await set(ended, "trial_ends_at = now() - interval '3 days'");
      await set(soon, "trial_ends_at = now() + interval '2 days'");
      await set(later, "trial_ends_at = now() + interval '20 days'");
      await set(paid, "status = 'active', current_period_end = now() + interval '1 day'");
      const ids = (r: { body: { due: { tenantId: string }[] } }) => r.body.due.map((x) => x.tenantId).filter((id) => [ended, soon, later, paid].includes(id));
      const week = await get('/admin/billing/due').expect(200);
      expect(ids(week)).toEqual([ended, paid, soon]);
      expect(week.body.due.find((x: { tenantId: string }) => x.tenantId === ended)).toMatchObject({
        status: 'trial', tenantName: 'Teacher', planName: 'محترف', ownerPhone: null, contactedAt: null, ownerEmail: expect.stringContaining('@'),
      });
      expect(ids(await get('/admin/billing/due?days=30').expect(200))).toEqual([ended, paid, soon, later]);
      expect((await get('/admin/billing/due?days=999')).status).toBe(400);
    });
  });
});
