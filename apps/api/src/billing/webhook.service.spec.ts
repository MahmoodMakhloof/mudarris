import { Logger } from '@nestjs/common';
import { AuditService } from '../audit/audit.service';
import { decryptToken } from './card-crypto';
import { FakeGateway } from './fake.gateway';
import { MemBillingStore, MemPlans, MemSubRepo, usage } from './mem-billing.testkit';
import { PaymentSucceededHooks } from './payment-hooks';
import { SubscriptionService } from './subscription.service';
import { WebhookService } from './webhook.service';

const T = '11111111-1111-4111-8111-111111111111';
const P = '22222222-2222-4222-8222-222222222222';
const KEY = Buffer.alloc(32, 7);
const NOW = new Date('2026-12-04T10:00:00Z');

function setup(state: ConstructorParameters<typeof MemSubRepo>[0] = {}, kind: 'initial' | 'renewal' = 'initial', amount = '199.00', key: Buffer | null = KEY) {
  const store = new MemBillingStore();
  const gw = new FakeGateway();
  const repo = new MemSubRepo(state);
  const subs = new SubscriptionService(repo, usage(10), new MemPlans(), () => NOW);
  const audited: unknown[] = [];
  const audit = { record: async (_t: unknown, e: unknown) => { audited.push(e); } } as unknown as AuditService;
  const hooks = new PaymentSucceededHooks();
  const fired: unknown[] = [];
  hooks.register({ onPaymentSucceeded: async (e) => { fired.push(e); } });
  const svc = new WebhookService(gw, store, subs, audit, hooks, key, () => NOW);
  store.payments.set(P, { id: P, tenantId: T, subscriptionId: 'sub1', kind, planCode: 'basic', interval: 'month', amountEgp: amount, status: 'pending', providerOrderId: `fake-order-${P}`, providerTxnId: null, createdAt: NOW, checkoutUrl: null });
  gw.createIntention({ paymentId: P, tenantId: T, amountPiasters: BigInt(Math.round(Number(amount) * 100)), currency: 'EGP', planCode: 'basic', email: 'a@b.c', saveCard: true });
  const send = (body: string) => svc.handle(body, {}, {});
  return { store, gw, repo, svc, send, audited, fired };
}

describe('WebhookService', () => {
  it('valid success activates, logs one receipt event, fires the hook', async () => {
    const { store, repo, gw, send, fired } = setup();
    const r = await send(gw.webhookFor(P, { success: true }));
    expect(r.status).toBe('processed');
    expect(store.payments.get(P)!.status).toBe('success');
    expect(repo.rec.state.status).toBe('active');
    expect(store.events.filter((e) => e.type === 'webhook_received')).toHaveLength(1);
    expect(fired).toHaveLength(1);
  });

  it('a pending=true callback changes nothing (no failed payment, no past_due) and does not burn the txn id', async () => {
    const { store, repo, gw, svc, send } = setup({ status: 'active', currentPeriodEnd: new Date('2026-12-03T10:00:00Z') }, 'renewal');
    const parsed = gw.parseWebhook(gw.webhookFor(P, { success: false, txnId: 'tw1' })) as Parameters<WebhookService['applyTransaction']>[0];
    const r = await svc.applyTransaction({ ...parsed, success: false, pending: true });
    expect(r.status).toBe('duplicate');
    expect(store.payments.get(P)!.status).toBe('pending');
    expect(repo.rec.state.status).toBe('active');
    expect(store.events.filter((e) => e.type === 'webhook_received')).toHaveLength(0);
    // the final success for the same txn still applies
    expect((await send(gw.webhookFor(P, { success: true, txnId: 'tw1' }))).status).toBe('processed');
    expect(store.payments.get(P)!.status).toBe('success');
  });

  it('replay of the same txn id is a duplicate and does not extend again', async () => {
    const { repo, gw, send, fired } = setup();
    const body = gw.webhookFor(P, { success: true, txnId: 't1' });
    await send(body);
    const end = repo.rec.state.currentPeriodEnd;
    const saves = repo.saves;
    expect((await send(body)).status).toBe('duplicate');
    expect(repo.rec.state.currentPeriodEnd).toEqual(end);
    expect(repo.saves).toBe(saves);
    expect(fired).toHaveLength(1);
  });

  it('a different success txn id after success is also a duplicate (no double extension)', async () => {
    const { repo, gw, send } = setup();
    await send(gw.webhookFor(P, { success: true, txnId: 't1' }));
    const end = repo.rec.state.currentPeriodEnd;
    expect((await send(gw.webhookFor(P, { success: true, txnId: 't2' }))).status).toBe('duplicate');
    expect(repo.rec.state.currentPeriodEnd).toEqual(end);
  });

  it('bad HMAC is rejected, writes nothing, and is audited', async () => {
    const { store, repo, gw, send, audited } = setup();
    const tampered = JSON.stringify({ ...JSON.parse(gw.webhookFor(P, { success: true })), success: false });
    const r = await send(tampered);
    expect(r).toEqual({ status: 'rejected', reason: 'bad_signature' });
    expect(store.events).toHaveLength(0);
    expect(store.payments.get(P)!.status).toBe('pending');
    expect(repo.saves).toBe(0);
    expect(audited).toEqual([expect.objectContaining({ action: 'billing.webhook_rejected' })]);
  });

  it('amount mismatch fails the payment, does not activate, alerts admin', async () => {
    const { store, repo, gw, send } = setup({}, 'initial', '199.00');
    const r = await send(gw.webhookFor(P, { success: true, amount: 29900n }));
    expect(r.status).toBe('processed');
    expect(store.payments.get(P)!.status).toBe('failed');
    expect(store.lastError(P)).toBe('amount_mismatch');
    expect(repo.rec.state.status).toBe('trial');
    expect(store.events.find((e) => e.type === 'admin_alert')?.payload).toMatchObject({ reason: 'amount_mismatch', expectedPiasters: '19900', receivedPiasters: '29900' });
  });

  it('unknown merchant_order_id is rejected (unknown_order) and logged, nothing activated', async () => {
    const { store, gw, send } = setup();
    const other = '33333333-3333-4333-8333-333333333333';
    const r = await send(gw.webhookFor(other, { success: true, amount: 100n }));
    expect(r).toEqual({ status: 'rejected', reason: 'unknown_order' });
    expect(store.events.map((e) => e.type)).toEqual(['webhook_unknown_order']);
    expect(store.events[0].tenantId).toBeNull();
  });

  it('Review Focus 1: a late failure with a new txn id after success is ignored', async () => {
    const { store, repo, gw, send } = setup();
    await send(gw.webhookFor(P, { success: true, txnId: 't1' }));
    const end = repo.rec.state.currentPeriodEnd;
    const r = await send(gw.webhookFor(P, { success: false, txnId: 't-late-fail' }));
    expect(r.status).toBe('duplicate');
    expect(store.payments.get(P)!.status).toBe('success');
    expect(repo.rec.state.status).toBe('active');
    expect(repo.rec.state.currentPeriodEnd).toEqual(end);
  });

  it('a success after a recorded failure is accepted and activates once', async () => {
    const { store, repo, gw, send, fired } = setup();
    await send(gw.webhookFor(P, { success: false, txnId: 'f1' }));
    expect(store.payments.get(P)!.status).toBe('failed');
    expect((await send(gw.webhookFor(P, { success: true, txnId: 's1' }))).status).toBe('processed');
    expect(store.payments.get(P)!.status).toBe('success');
    expect(repo.rec.state.status).toBe('active');
    expect(fired).toHaveLength(1);
    expect((await send(gw.webhookFor(P, { success: true, txnId: 's1' }))).status).toBe('duplicate');
  });

  it('renewal failure marks past_due; first-payment failure leaves state unchanged', async () => {
    const expired = new Date('2026-12-01T00:00:00Z');
    const a = setup({ status: 'active', currentPeriodEnd: expired }, 'renewal');
    await a.send(a.gw.webhookFor(P, { success: false }));
    expect(a.repo.rec.state.status).toBe('past_due');
    const b = setup({}, 'initial');
    await b.send(b.gw.webhookFor(P, { success: false }));
    expect(b.repo.rec.state.status).toBe('trial');
    expect(b.repo.saves).toBe(0);
  });

  describe('saved card', () => {
    const tokOpts = { token: 'tok_plain_123', last4: '4242', brand: 'visa' };

    it('token after success: stored encrypted, last4 kept, previous card deactivated', async () => {
      const { store, gw, send } = setup();
      await send(gw.webhookFor(P, { success: true }));
      expect((await send(gw.tokenWebhookFor(P, tokOpts))).status).toBe('processed');
      const c = store.cards[0];
      expect(c.token).not.toBe('tok_plain_123');
      expect(decryptToken(c.token, KEY)).toBe('tok_plain_123');
      expect(c.last4).toBe('4242');
      // New card replaces the old one.
      await send(gw.tokenWebhookFor(P, { token: 'tok_two', last4: '1111', brand: 'master', orderId: `fake-order-${P}` }));
      expect(store.cards.filter((x) => x.isActive)).toHaveLength(1);
      expect(store.cards.find((x) => x.isActive)!.last4).toBe('1111');
    });

    it('token before transaction (no paymentId): parked encrypted, attached when the success lands', async () => {
      const { store, gw, send } = setup();
      const r = await send(gw.tokenWebhookFor(null, { ...tokOpts, orderId: `fake-order-${P}` }));
      expect(r.status).toBe('processed');
      // Matched by provider_order_id but the payment is still pending: parked, never plaintext.
      const pending = store.events.find((e) => e.type === 'card_token_pending')!;
      expect(JSON.stringify(pending.payload)).not.toContain('tok_plain_123');
      expect(store.cards).toHaveLength(0);
      await send(gw.webhookFor(P, { success: true }));
      expect(store.cards).toHaveLength(1);
      expect(decryptToken(store.cards[0].token, KEY)).toBe('tok_plain_123');
      expect(store.events.some((e) => e.type === 'card_token_attached')).toBe(true);
    });

    it('token with an order id no payment has yet: parked with null tenant, attached later by order id', async () => {
      const { store, gw, send } = setup();
      store.payments.get(P)!.providerOrderId = null; // the intention id was not stored yet
      await send(gw.tokenWebhookFor(null, { ...tokOpts, orderId: `fake-order-${P}` }));
      expect(store.events.find((e) => e.type === 'card_token_pending')!.tenantId).toBeNull();
      await send(gw.webhookFor(P, { success: true })); // callback brings orderId fake-order-P
      expect(store.cards).toHaveLength(1);
    });

    it('replayed token callback does not store a second card', async () => {
      const { store, gw, send } = setup();
      await send(gw.webhookFor(P, { success: true }));
      const body = gw.tokenWebhookFor(P, tokOpts);
      await send(body);
      expect((await send(body)).status).toBe('duplicate');
      expect(store.cards).toHaveLength(1);
    });

    it('token with a bad HMAC is rejected', async () => {
      const { gw, send } = setup();
      const bad = JSON.stringify({ ...JSON.parse(gw.tokenWebhookFor(P, tokOpts)), last4: '9999' });
      expect((await send(bad)).reason).toBe('bad_signature');
    });
  });

  it('token callback without BILLING_ENC_KEY: 500, nothing written, idempotency id left free, error logged', async () => {
    const { store, gw } = setup({}, 'initial', '199.00', null);
    const errSpy = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    const noKey = new WebhookService(gw, store, new SubscriptionService(new MemSubRepo(), usage(10), new MemPlans(), () => NOW), { record: async () => undefined } as unknown as AuditService, new PaymentSucceededHooks(), null, () => NOW);
    await expect(noKey.handle(gw.tokenWebhookFor(P, { token: 'tok_k' }), {}, {})).rejects.toMatchObject({ status: 500 });
    expect(store.events).toHaveLength(0);
    expect(errSpy).toHaveBeenCalled();
    // After the key is configured, the same callback (a Paymob retry) works.
    const withKey = new WebhookService(gw, store, new SubscriptionService(new MemSubRepo(), usage(10), new MemPlans(), () => NOW), { record: async () => undefined } as unknown as AuditService, new PaymentSucceededHooks(), KEY, () => NOW);
    expect((await withKey.handle(gw.tokenWebhookFor(P, { token: 'tok_k' }), {}, {})).status).toBe('processed');
    expect(store.events.some((e) => e.type === 'card_token_pending')).toBe(true);
    errSpy.mockRestore();
  });

  it('leak test: plaintext card token is in no event, no payment raw and no log line (token-first and inline flows)', async () => {
    const lines: string[] = [];
    const spies = (['log', 'warn', 'error', 'debug', 'verbose'] as const).map((m) =>
      jest.spyOn(Logger.prototype, m).mockImplementation((...a: unknown[]) => { lines.push(JSON.stringify(a)); }),
    );
    const PLAIN = 'tok_SECRET_PLAINTEXT_9f3a';
    const rawOf = (store: MemBillingStore) => JSON.stringify({ events: store.events.map((e) => e.payload), raws: store.rawWrites });
    // token first, then transaction
    const a = setup();
    await a.send(a.gw.tokenWebhookFor(null, { token: PLAIN, orderId: `fake-order-${P}` }));
    await a.send(a.gw.webhookFor(P, { success: true }));
    expect(a.store.cards).toHaveLength(1);
    expect(rawOf(a.store)).not.toContain(PLAIN);
    // transaction with inline token
    const b = setup();
    await b.send(b.gw.webhookFor(P, { success: true, token: PLAIN }));
    expect(b.store.cards).toHaveLength(1);
    expect(rawOf(b.store)).not.toContain(PLAIN);
    expect(b.store.rawWrites.length).toBeGreaterThan(0);
    expect(lines.join('\n')).not.toContain(PLAIN);
    spies.forEach((s) => s.mockRestore());
  });
});
