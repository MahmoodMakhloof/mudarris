import { randomUUID } from 'node:crypto';
import type { PoolClient } from 'pg';
import { PLANS } from '../../src/billing/plans';
import { createTestDb, TestDb } from '../support/db';

/** Written, owner-run (needs Postgres). No beforeEach truncate: it would wipe the seeded `plans`. */
describe('migration 0031 billing', () => {
  let db: TestDb;
  beforeAll(async () => {
    db = await createTestDb();
  }, 120_000);
  afterAll(async () => {
    await db?.destroy();
  }, 120_000);

  const newTenant = async () => {
    const id = randomUUID();
    await db.owner.query('insert into tenants(id, display_name) values ($1, $2)', [id, 'T']);
    return id;
  };
  const sub = (id: string, tenant: string, status: string) =>
    db.owner.query(
      `insert into subscriptions(id, tenant_id, plan_code, interval, price_egp, status) values ($1, $2, 'pro', 'month', 0, $3)`,
      [id, tenant, status],
    );
  const asApp = async <T>(setting: [string, string], fn: (c: PoolClient) => Promise<T>): Promise<T> => {
    const c = await db.app.connect();
    try {
      await c.query('begin');
      await c.query('select set_config($1, $2, true)', setting);
      const r = await fn(c);
      await c.query('commit');
      return r;
    } finally {
      c.release();
    }
  };

  it('seed rows match PLANS', async () => {
    const { rows } = await db.owner.query(
      'select code, name_ar, price_month_egp, price_year_egp, max_students, max_assistants from plans order by sort',
    );
    expect(rows).toEqual(
      (['basic', 'pro', 'center'] as const).map((code) => ({
        code,
        name_ar: PLANS[code].nameAr,
        price_month_egp: PLANS[code].priceMonthEgp,
        price_year_egp: PLANS[code].priceYearEgp,
        max_students: PLANS[code].maxStudents,
        max_assistants: PLANS[code].maxAssistants,
      })),
    );
  });

  it('billing tables force RLS', async () => {
    const { rows } = await db.owner.query(
      `select relname, relrowsecurity, relforcerowsecurity from pg_class
       where relname = any($1::text[]) order by relname`,
      [['subscriptions', 'billing_cards', 'billing_payments', 'billing_events', 'referral_rewards', 'family_invite_links', 'onboarding_milestones', 'lifecycle_events', 'tenant_billing_summary']],
    );
    expect(rows).toHaveLength(9);
    for (const r of rows) expect({ t: r.relname, rls: r.relrowsecurity, force: r.relforcerowsecurity }).toEqual({ t: r.relname, rls: true, force: true });
  });

  it('a tenant sees only its own subscriptions; app.platform=on sees all', async () => {
    const [a, b] = [await newTenant(), await newTenant()];
    await sub(randomUUID(), a, 'trial');
    await sub(randomUUID(), b, 'trial');
    const own = await asApp(['app.tenant_id', a], async (c) => (await c.query('select tenant_id from subscriptions')).rows);
    expect(own).toEqual([{ tenant_id: a }]);
    const all = await asApp(['app.platform', 'on'], async (c) => (await c.query('select tenant_id from subscriptions where tenant_id = any($1)', [[a, b]])).rows);
    expect(all.map((r) => r.tenant_id).sort()).toEqual([a, b].sort());
    const none = await asApp(['app.platform', 'off'], async (c) => (await c.query('select 1 from subscriptions')).rows);
    expect(none).toEqual([]);
  });

  it('a second non-cancelled subscription for one tenant violates the partial unique index', async () => {
    const t = await newTenant();
    await sub(randomUUID(), t, 'trial');
    await expect(sub(randomUUID(), t, 'active')).rejects.toMatchObject({ code: '23505' });
    await db.owner.query("update subscriptions set status = 'cancelled' where tenant_id = $1", [t]);
    await expect(sub(randomUUID(), t, 'active')).resolves.toBeDefined();
  });

  it('billing_payments.provider_txn_id is unique', async () => {
    const t = await newTenant();
    const s = randomUUID();
    await sub(s, t, 'trial');
    const pay = (id: string) =>
      db.owner.query(
        `insert into billing_payments(id, tenant_id, subscription_id, kind, plan_code, interval, amount_egp, provider_txn_id)
         values ($1, $2, $3, 'initial', 'pro', 'month', 399, 'txn-1')`,
        [id, t, s],
      );
    await pay(randomUUID());
    await expect(pay(randomUUID())).rejects.toMatchObject({ code: '23505' });
  });

  it('referral_rewards allows one reward per referred tenant', async () => {
    const [a, b] = [await newTenant(), await newTenant()];
    const ins = () =>
      db.owner.query("insert into referral_rewards(id, referrer_tenant_id, referred_tenant_id, source) values ($1, $2, $3, 'teacher')", [randomUUID(), a, b]);
    await ins();
    await expect(ins()).rejects.toMatchObject({ code: '23505' });
  });
});
