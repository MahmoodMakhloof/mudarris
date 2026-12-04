import { randomUUID } from 'node:crypto';
import type { INestApplication } from '@nestjs/common';
import { encryptToken } from '../../src/billing/card-crypto';
import { FakeGateway } from '../../src/billing/fake.gateway';
import { PAYMENT_GATEWAY } from '../../src/billing/payment-gateway';
import { BillingJob } from '../../src/jobs/billing.job';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

/** Written, owner-run (needs Postgres + Redis). BILLING_GATEWAY=fake binds the FakeGateway. */
describe('BillingJob (DB)', () => {
  let db: TestDb;
  let app: INestApplication;
  let gw: FakeGateway;
  let job: BillingJob;
  const key = Buffer.alloc(32, 3);
  const tenant = randomUUID();
  const sub = randomUUID();

  beforeAll(async () => {
    db = await createTestDb();
    ({ app } = await createTestApp(db, { env: { BILLING_GATEWAY: 'fake', BILLING_JOBS_ENABLED: false, BILLING_ENC_KEY: key.toString('base64') } }));
    gw = app.get<FakeGateway>(PAYMENT_GATEWAY);
    job = app.get(BillingJob);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await db?.destroy();
  }, 120_000);

  beforeEach(async () => {
    await db.owner.query('delete from billing_cards');
    await db.owner.query('delete from billing_payments');
    await db.owner.query('delete from subscriptions where tenant_id = $1', [tenant]);
    await db.owner.query('insert into tenants(id, display_name) values ($1, $2) on conflict do nothing', [tenant, 'T']);
    await db.owner.query(
      `insert into subscriptions(id, tenant_id, plan_code, interval, price_egp, status, current_period_end, payment_method, auto_renew)
       values ($1, $2, 'pro', 'month', 399, 'active', '2027-01-10T10:00:00Z', 'card', true)`,
      [sub, tenant],
    );
    await db.owner.query(`insert into billing_cards(id, tenant_id, subscription_id, provider_token, last4) values ($1, $2, $3, $4, '4242')`, [randomUUID(), tenant, sub, encryptToken('tok_e2e', key)]);
  });

  it('expiry day charges once from the stored token and extends; a second run the same Cairo day does nothing', async () => {
    const now = new Date('2027-01-10T11:00:00Z');
    await job.runOnce(now);
    await job.runOnce(new Date('2027-01-10T15:00:00Z'));
    expect(gw.calls.filter((c) => c.method === 'chargeToken')).toHaveLength(1);
    const p = await db.owner.query(`select status, kind from billing_payments where tenant_id = $1`, [tenant]);
    expect(p.rows).toEqual([{ status: 'success', kind: 'renewal' }]);
    const s = await db.owner.query('select status, current_period_end from subscriptions where tenant_id = $1', [tenant]);
    expect(s.rows[0].status).toBe('active');
    expect(new Date(s.rows[0].current_period_end).getTime()).toBeGreaterThan(new Date('2027-01-10T10:00:00Z').getTime());
  });

  it('dryRun writes no payments', async () => {
    const r = await job.runOnce(new Date('2027-01-10T11:00:00Z'), { dryRun: true });
    expect(r.charged).toBe(1);
    expect((await db.owner.query('select 1 from billing_payments')).rowCount).toBe(0);
  });
});
