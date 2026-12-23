import { randomUUID } from 'node:crypto';
import type { Kysely } from 'kysely';
import { createKysely } from '../../src/db/kysely';
import type { DB } from '../../src/db/schema';
import { KyselyPlanCatalog } from '../../src/billing/plan-catalog';
import { KyselySubscriptionRepo, KyselyUsageCounter } from '../../src/billing/subscription.repo';
import { SubscriptionService } from '../../src/billing/subscription.service';
import { trialEndsAtFor } from '../../src/billing/subscription-machine';
import { withPlatform } from '../../src/tenancy/with-platform';
import { createTestDb, TestDb } from '../support/db';

/** Written, owner-run (needs Postgres). */
describe('SubscriptionService against Postgres', () => {
  let db: TestDb;
  let kdb: Kysely<DB>;
  const svc = new SubscriptionService(new KyselySubscriptionRepo(), new KyselyUsageCounter(), new KyselyPlanCatalog());
  beforeAll(async () => {
    db = await createTestDb();
    kdb = createKysely(db.appUrl, 2);
  }, 120_000);
  afterAll(async () => {
    await kdb?.destroy();
    await db?.destroy();
  }, 120_000);

  it('applyPayment writes subscription, tenants.status, summary and an event in one transaction', async () => {
    const tenant = randomUUID();
    await db.owner.query('insert into tenants(id, display_name) values ($1, $2)', [tenant, 'T']);
    await db.owner.query(
      `insert into subscriptions(id, tenant_id, plan_code, interval, price_egp, status, trial_ends_at) values ($1, $2, 'pro', 'month', 0, 'trial', $3)`,
      [randomUUID(), tenant, trialEndsAtFor(new Date(), 30)],
    );
    await withPlatform(kdb, (trx) => svc.applyPayment(trx, tenant, { planCode: 'basic', interval: 'month', amountEgp: '199.00', paidAt: new Date() }), { tenantId: tenant });
    const t = await db.owner.query('select status from tenants where id = $1', [tenant]);
    const s = await db.owner.query('select status, plan_code, plan_name from tenant_billing_summary where tenant_id = $1', [tenant]);
    const e = await db.owner.query(`select 1 from billing_events where tenant_id = $1 and type = 'payment_applied'`, [tenant]);
    expect(t.rows[0].status).toBe('active');
    expect(s.rows[0]).toMatchObject({ status: 'active', plan_code: 'basic', plan_name: 'أساسي' });
    expect(e.rowCount).toBe(1);
  });
});
