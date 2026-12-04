import { randomUUID } from 'node:crypto';
import type { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { FakeGateway } from '../../src/billing/fake.gateway';
import { PAYMENT_GATEWAY } from '../../src/billing/payment-gateway';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

/** Written, owner-run (needs Postgres + Redis). BILLING_GATEWAY=fake binds the FakeGateway. */
describe('POST /billing/paymob/webhook', () => {
  let db: TestDb;
  let app: INestApplication;
  let gw: FakeGateway;
  const tenant = randomUUID();
  const payment = randomUUID();

  beforeAll(async () => {
    db = await createTestDb();
    ({ app } = await createTestApp(db, { env: { BILLING_GATEWAY: 'fake', BILLING_ENC_KEY: Buffer.alloc(32, 3).toString('base64') } }));
    gw = app.get<FakeGateway>(PAYMENT_GATEWAY);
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
    const sub = randomUUID();
    await db.owner.query(
      `insert into subscriptions(id, tenant_id, plan_code, interval, price_egp, status, trial_ends_at) values ($1, $2, 'pro', 'month', 0, 'trial', now() + interval '10 days')`,
      [sub, tenant],
    );
    await db.owner.query(
      `insert into billing_payments(id, tenant_id, subscription_id, kind, plan_code, interval, amount_egp, provider_order_id) values ($1, $2, $3, 'initial', 'basic', 'month', '199.00', $4)`,
      [payment, tenant, sub, `fake-order-${payment}`],
    );
    await gw.createIntention({ paymentId: payment, tenantId: tenant, amountPiasters: 19900n, currency: 'EGP', planCode: 'basic', email: 'a@b.c', saveCard: true });
  });

  const post = (body: string) => request(app.getHttpServer()).post('/billing/paymob/webhook').set('Content-Type', 'application/json').send(body);

  it('unauthenticated POST with a valid HMAC activates once; a replay is a duplicate', async () => {
    const body = gw.webhookFor(payment, { success: true, txnId: 'e2e-1' });
    const a = await post(body).expect(200);
    expect(a.body.status).toBe('processed');
    expect((await post(body).expect(200)).body.status).toBe('duplicate');
    const s = await db.owner.query('select status from subscriptions where tenant_id = $1', [tenant]);
    expect(s.rows[0].status).toBe('active');
  });

  it('a bad HMAC is 401 and changes nothing', async () => {
    const tampered = JSON.stringify({ ...JSON.parse(gw.webhookFor(payment, { success: true })), hmac: 'x' });
    await post(tampered).expect(401);
    const p = await db.owner.query('select status from billing_payments where id = $1', [payment]);
    expect(p.rows[0].status).toBe('pending');
  });

  it('a token callback before the transaction callback is parked, then the card is attached', async () => {
    await post(gw.tokenWebhookFor(null, { token: 'tok_e2e', orderId: `fake-order-${payment}` })).expect(200);
    expect((await db.owner.query('select 1 from billing_cards')).rowCount).toBe(0);
    await post(gw.webhookFor(payment, { success: true, txnId: 'e2e-2' })).expect(200);
    const c = await db.owner.query('select provider_token, last4 from billing_cards where tenant_id = $1', [tenant]);
    expect(c.rowCount).toBe(1);
    expect(c.rows[0].provider_token).not.toBe('tok_e2e');
  });
});
