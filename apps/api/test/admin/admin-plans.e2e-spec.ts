import { randomBytes, randomUUID } from 'node:crypto';
import type { INestApplication } from '@nestjs/common';
import { sign } from 'jsonwebtoken';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands } from '../support/sync';

const card = () => Array.from({ length: 8 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[Math.floor(Math.random() * 32)]).join('');

/** Plans, the free trial and the website's price switch, as the plans page of the admin site uses them. */
describe('admin: plans', () => {
  let db: TestDb;
  let app: INestApplication;
  let admin: { email: string; bearer: { Authorization: string } };
  let ipN = 0;

  beforeAll(async () => {
    db = await createTestDb();
    ({ app } = await createTestApp(db, { trustProxy: 1, env: { BILLING_GATEWAY: 'fake' } }));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await db?.destroy();
  }, 120_000);
  // Every test starts with one admin, no teachers and the three seeded plans.
  beforeEach(async () => {
    await db.truncate();
    const [id, sid] = [randomUUID(), randomUUID()];
    await db.owner.query("insert into platform_admins(id, email, password_hash, totp_secret_enc) values ($1, 'owner@admin.test', 'x', '\\x00')", [id]);
    await db.owner.query("insert into platform_admin_sessions(id, admin_id, token_hash, absolute_expires_at) values ($1, $2, $3, now() + interval '12 hours')", [sid, id, randomBytes(32)]);
    admin = { email: 'owner@admin.test', bearer: { Authorization: `Bearer ${sign({ sub: id, sid, typ: 'admin' }, loadEnv().ADMIN_JWT_SECRET, { algorithm: 'HS256', expiresIn: 600 })}` } };
    await db.owner.query("update billing_settings set trial_days = 30, trial_plan_code = 'pro', prices_public = false");
    await db.owner.query("delete from plans where code not in ('basic','pro','center')");
    await db.owner.query('update plans set is_active = false, is_recommended = false');
    await db.owner.query(`update plans p set name_ar = s.n, tagline = '', price_month_egp = s.m, price_year_egp = s.m * 10, max_students = s.st, max_assistants = s.a, is_active = true, is_recommended = (p.code = 'pro')
      from (values ('basic','أساسي',199,120,1), ('pro','محترف',399,400,5), ('center','خبير',699,null,15)) s(code, n, m, st, a) where s.code = p.code`);
  });

  const http = () => request(app.getHttpServer());
  const signup = async () => {
    const r = await http().post('/auth/signup').set('X-Forwarded-For', `10.79.0.${++ipN}`)
      .send({ email: `p-${randomUUID()}@x.com`, password: 'password123', displayName: 'Owner', teacherName: 'Teacher', acceptTerms: true }).expect(201);
    return { id: r.body.tenant.id as string, token: r.body.accessToken as string };
  };
  const plan = (o: object = {}) => ({ nameAr: 'محترف', tagline: 'لأغلب المدرسين', priceMonthEgp: '399', priceYearEgp: '3990', maxStudents: 400, maxAssistants: 5, recommended: true, visible: true, reason: 'اختبار', ...o });
  const put = (code: string, body: object) => http().put(`/admin/plans/${code}`).set(admin.bearer).send(body);
  const list = async () => (await http().get('/admin/plans').set(admin.bearer).expect(200)).body as { plans: ({ code: string; nameAr: string; teachers: object } & Record<string, unknown>)[]; history: Record<string, unknown>[] };
  const onSale = async () => (await http().get('/billing/plans').expect(200)).body as { plans: ({ code: string; nameAr: string } & Record<string, unknown>)[]; trial: object; pricesPublic: boolean };
  const summary = async (t: string) => (await db.owner.query('select plan_code, plan_name, max_students, max_assistants from tenant_billing_summary where tenant_id = $1', [t])).rows[0];
  const pay = (t: string, planCode: string) => http().post(`/admin/tenants/${t}/record-payment`).set(admin.bearer).send({ paymentId: randomUUID(), planCode, interval: 'month', method: 'cash', reason: 'paid' });

  it('adds a plan: teachers see it in price order, and the history says who and why', async () => {
    const r = await http().post('/admin/plans').set(admin.bearer).send(plan({ nameAr: '  البداية ', priceMonthEgp: '99.5', priceYearEgp: '995', maxStudents: 40, maxAssistants: 0, recommended: false, reason: 'باقة صغيرة' })).expect(201);
    expect(r.body).toMatchObject({ nameAr: 'البداية', priceMonthEgp: '99.50', priceYearEgp: '995.00', visible: true });
    expect((await onSale()).plans.map((p) => p.nameAr)).toEqual(['البداية', 'أساسي', 'محترف', 'خبير']);
    const { history } = await list();
    expect(history[0]).toMatchObject({ action: 'admin.plan_created', by: admin.email, reason: 'باقة صغيرة', planName: 'البداية', changes: { priceMonthEgp: [null, '99.50'] } });
  });

  it('a new price is for new payments: what a teacher already paid, and the revenue, stay', async () => {
    const t = await signup();
    await pay(t.id, 'pro').expect(200);
    const mrr = async () => (await http().get('/admin/metrics/mrr').set(admin.bearer).expect(200)).body.mrrPiasters;
    const before = await mrr();
    await put('pro', plan({ priceMonthEgp: '450', priceYearEgp: '4500', reason: 'زيادة' })).expect(200);
    expect((await onSale()).plans[1]).toMatchObject({ code: 'pro', priceMonthEgp: '450.00', priceYearEgp: '4500.00' });
    expect((await db.owner.query('select price_egp from subscriptions where tenant_id = $1', [t.id])).rows).toEqual([{ price_egp: '399.00' }]);
    expect(await mrr()).toBe(before);
    expect((await pay(t.id, 'pro').expect(200)).body.amountEgp).toBe('450.00');
    expect((await list()).history[0]).toMatchObject({ changes: { priceMonthEgp: ['399.00', '450.00'], priceYearEgp: ['3990.00', '4500.00'] } });
  });

  it('a new name or limit reaches every teacher on the plan, and their devices, at once; other plans are not touched', async () => {
    const [a, b, other] = [await signup(), await signup(), await signup()];
    await pay(other.id, 'center').expect(200);
    const head = async (t: { token: string }) => (await http().get('/sync/changes').query({ after: 0 }).set('Authorization', `Bearer ${t.token}`).expect(200)).body as { next: number; changes: { entity: string; data: Record<string, unknown> }[] };
    const [ha, ho] = [await head(a), await head(other)];
    await put('pro', plan({ nameAr: 'محترف بلس', maxStudents: 500 })).expect(200);
    for (const t of [a, b]) expect(await summary(t.id)).toEqual({ plan_code: 'pro', plan_name: 'محترف بلس', max_students: 500, max_assistants: 5 });
    const now = await http().get('/sync/changes').query({ after: ha.next }).set('Authorization', `Bearer ${a.token}`).expect(200);
    expect(now.body.changes).toMatchObject([{ entity: 'tenant_billing_summary', data: { planCode: 'pro', planName: 'محترف بلس', maxStudents: 500 } }]);
    expect((await head(other)).next).toBe(ho.next);
    expect((await http().get('/billing/subscription').set('Authorization', `Bearer ${a.token}`).expect(200)).body).toMatchObject({ planName: 'محترف بلس', limits: { maxStudents: 500 } });
    expect((await list()).plans.find((p) => p.code === 'pro')!.teachers).toEqual({ paying: 0, trial: 2, suspended: 0 });
  });

  it('lowering a limit below what teachers use asks first, then keeps their students and stops new ones', async () => {
    const t = await signup();
    await signup();
    const add = (n: number) => Array.from({ length: n }, () => cmd('student.create', { id: randomUUID(), cardCode: card(), name: 'طالب' }));
    expect((await postCommands(app, t.token, add(3))).body.results.map((r) => r.status)).toEqual(['applied', 'applied', 'applied']);
    const asked = await put('pro', plan({ maxStudents: 2 })).expect(409);
    expect(asked.body.error).toMatchObject({ code: 'plan_limits_in_use', details: { teachers: 1 } });
    expect((await onSale()).plans[1]).toMatchObject({ maxStudents: 400 });
    await put('pro', plan({ maxStudents: 2, confirm: true })).expect(200);
    expect((await db.owner.query("select count(*)::int n from students where tenant_id = $1 and status = 'active'", [t.id])).rows[0].n).toBe(3);
    expect((await postCommands(app, t.token, add(1))).body.results).toMatchObject([{ status: 'rejected', code: 'plan_limit_reached' }]);
    // Raising it back needs no second yes, and works for the next student.
    await put('pro', plan({ maxStudents: 10 })).expect(200);
    expect((await postCommands(app, t.token, add(1))).body.results).toMatchObject([{ status: 'applied' }]);
  });

  it('hiding: gone for new teachers, kept by whoever paid for it; the last visible plan stays', async () => {
    const [paid, trial] = [await signup(), await signup()];
    await pay(paid.id, 'pro').expect(200);
    await put('pro', plan({ visible: false })).expect(200);
    expect((await onSale()).plans.map((p) => p.code)).toEqual(['basic', 'center']);
    const checkout = (t: { token: string }) => http().post('/billing/checkout').set('Authorization', `Bearer ${t.token}`).send({ planCode: 'pro', interval: 'month' });
    await checkout(paid).expect(201);
    expect((await checkout(trial)).body.error.code).toBe('plan_not_available');
    // The same name can start again as a new plan at a new price: this is how old teachers keep the old one.
    const again = await http().post('/admin/plans').set(admin.bearer).send(plan({ priceMonthEgp: '499', priceYearEgp: '4990' })).expect(201);
    expect((await put('pro', plan())).body.error.code).toBe('plan_name_taken');
    await put('basic', plan({ nameAr: 'أساسي', visible: false, recommended: false })).expect(200);
    await put('center', plan({ nameAr: 'خبير', visible: false, recommended: false })).expect(200);
    expect((await put(again.body.code, plan({ priceMonthEgp: '499', priceYearEgp: '4990', visible: false }))).body.error.code).toBe('last_visible_plan');
  });

  it('one recommended plan at a time', async () => {
    await put('basic', plan({ nameAr: 'أساسي', maxStudents: 120, maxAssistants: 1, priceMonthEgp: '199', priceYearEgp: '1990', recommended: true })).expect(200);
    expect((await list()).plans.filter((p) => p.recommended).map((p) => p.code)).toEqual(['basic']);
  });

  it('refuses slipped digits, missing reasons, unknown fields and unknown plans, and writes nothing', async () => {
    for (const bad of [{ priceYearEgp: '39900' }, { priceYearEgp: '399', priceMonthEgp: '400' }, { priceMonthEgp: '0', priceYearEgp: '0' }, { priceMonthEgp: '-5' }, { priceMonthEgp: 399 }, { maxStudents: 0 }, { maxStudents: 1.5 }, { nameAr: ' ' }, { reason: ' ' }, { code: 'x' }])
      expect([bad, (await put('pro', plan(bad))).status]).toEqual([bad, 400]);
    expect((await put('nope', plan())).body.error.code).toBe('plan_not_found');
    expect((await put('NOT-A-CODE', plan())).status).toBe(404);
    // Saving what is already there is not a change.
    const { history } = await list();
    await put('pro', plan({ tagline: '' })).expect(200);
    expect((await list()).history).toHaveLength(history.length);
  });

  it('the trial: teachers who sign up from now on get the new one, a running trial keeps its own', async () => {
    const before = await signup();
    const end = async (t: string) => (await db.owner.query('select plan_code, trial_ends_at from subscriptions where tenant_id = $1', [t])).rows[0] as { plan_code: string; trial_ends_at: Date };
    const old = await end(before.id);
    const settings = (o: object) => http().put('/admin/billing/settings').set(admin.bearer).send({ trialDays: 14, trialPlanCode: 'basic', pricesPublic: false, reason: 'تجربة أقصر', ...o });
    await settings({}).expect(200);
    const after = await signup();
    expect(await end(before.id)).toEqual(old);
    const fresh = await end(after.id);
    expect(fresh.plan_code).toBe('basic');
    expect(Math.round((fresh.trial_ends_at.getTime() - Date.now()) / 86_400_000)).toBeGreaterThanOrEqual(14);
    expect(Math.round((fresh.trial_ends_at.getTime() - Date.now()) / 86_400_000)).toBeLessThanOrEqual(15);
    expect(await summary(after.id)).toEqual({ plan_code: 'basic', plan_name: 'أساسي', max_students: 120, max_assistants: 1 });
    expect((await onSale())).toMatchObject({ trial: { days: 14, planName: 'أساسي' }, pricesPublic: false });
    await settings({ pricesPublic: true, reason: 'الأسعار اتأكدت' }).expect(200);
    expect((await onSale()).pricesPublic).toBe(true);
    expect((await http().get('/admin/billing/settings').set(admin.bearer).expect(200)).body).toEqual({ paymentsOpen: true, trialDays: 14, trialPlanCode: 'basic', pricesPublic: true });
    expect((await list()).history.slice(0, 2)).toMatchObject([
      { action: 'admin.billing_settings_changed', reason: 'الأسعار اتأكدت', changes: { pricesPublic: [false, true] } },
      { action: 'admin.billing_settings_changed', changes: { trialDays: [30, 14], trialPlanCode: ['محترف', 'أساسي'] } },
    ]);
    for (const bad of [{ trialDays: 6 }, { trialDays: 91 }, { pricesPublic: 'yes' }]) expect((await settings(bad)).status).toBe(400);
    expect((await settings({ trialPlanCode: 'gone' })).body.error.code).toBe('plan_not_found');
  });

  it('two changes at the same moment: both are applied, one after the other', async () => {
    const rs = await Promise.all([1, 2, 3, 4].map((i) => http().post('/admin/plans').set(admin.bearer).send(plan({ nameAr: 'توأم', recommended: i % 2 === 0 }))));
    expect(rs.map((r) => r.status).sort()).toEqual([201, 409, 409, 409]);
    expect((await list()).plans.filter((p) => p.recommended)).toHaveLength(1);
  });

  it('only server code in the platform context can write the catalogue', async () => {
    const c = await db.app.connect();
    try {
      expect((await c.query("update plans set price_month_egp = 1 where code = 'pro'")).rowCount).toBe(0);
      expect((await c.query('update billing_settings set prices_public = true')).rowCount).toBe(0);
      await expect(c.query("insert into plans(code, name_ar, price_month_egp, price_year_egp, max_assistants) values ('free', 'مجاني', 0, 0, 0)")).rejects.toMatchObject({ code: '42501' });
      await expect(c.query("delete from plans where code = 'pro'")).rejects.toMatchObject({ code: '42501' });
      expect((await c.query("select count(*)::int n from audit_log where entity = 'plan'")).rows[0].n).toBe(0);
    } finally {
      c.release();
    }
  });
});
