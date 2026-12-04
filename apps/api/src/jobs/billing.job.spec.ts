import { AuditService } from '../audit/audit.service';
import { encryptToken } from '../billing/card-crypto';
import { FakeGateway } from '../billing/fake.gateway';
import { MemBillingStore, MemSubRepo, usage, type MemCard } from '../billing/mem-billing.testkit';
import type { PaymentRow } from '../billing/billing.store';
import { PaymentSucceededHooks } from '../billing/payment-hooks';
import type { SubState } from '../billing/subscription-machine';
import { SubscriptionService } from '../billing/subscription.service';
import { WebhookService } from '../billing/webhook.service';
import type { EmailMessage } from '../email/email-sender';
import type { NotificationService } from '../notifications/notification.service';
import { BillingJob } from './billing.job';

const T = 't1';
const KEY = Buffer.alloc(32, 7);
const END = new Date('2027-01-10T10:00:00Z'); // Cairo 12:00 on 2027-01-10 (UTC+2)
const at = (iso: string) => new Date(iso);

class TenantRepo extends MemSubRepo {
  async load(_t?: unknown, tenant?: string) {
    if (tenant === 'bad') throw new Error('boom');
    return super.load();
  }
}

function setup(state: Partial<SubState> = {}, o: { card?: boolean; students?: number; due?: string[] } = {}) {
  const store = new MemBillingStore();
  store.dueTenants = o.due ?? [T];
  if (o.card !== false) {
    const c: MemCard = { tenantId: T, subscriptionId: 'sub1', token: encryptToken('card-token-123', KEY), last4: '4242', brand: 'visa', fingerprint: 'fp', isActive: true };
    store.cards.push(c);
  }
  const gw = new FakeGateway();
  const repo = new TenantRepo({ status: 'active', planCode: 'pro', interval: 'month', trialEndsAt: null, currentPeriodEnd: END, paymentMethod: 'card', ...state });
  let nowRef = new Date();
  const subs = new SubscriptionService(repo, usage(o.students ?? 10), () => nowRef);
  const audit = { record: async () => undefined } as unknown as AuditService;
  const webhook = new WebhookService(gw, store, subs, audit, new PaymentSucceededHooks(), KEY, () => nowRef);
  const alerts: { kind: string; title: string; dedupeKey: string }[] = [];
  const notifications = { enqueue: async (_t: unknown, _tenant: string, n: { kind: string; rendered: { title: string }; dedupeKey: string }) => { alerts.push({ kind: n.kind, title: n.rendered.title, dedupeKey: n.dedupeKey }); return { id: 'n', deliveries: 0 }; } } as unknown as NotificationService;
  const sent: EmailMessage[] = [];
  const job = new BillingJob(store, gw, repo, usage(o.students ?? 10), subs, webhook, notifications, { send: async (m) => { sent.push(m); } }, KEY);
  const run = (iso: string, opts?: { dryRun?: boolean }) => {
    nowRef = at(iso);
    store.clock = () => nowRef;
    return job.runOnce(nowRef, opts);
  };
  const charges = () => gw.calls.filter((c) => c.method === 'chargeToken');
  const renewals = () => [...store.payments.values()].filter((p) => p.kind === 'renewal');
  return { store, gw, repo, job, run, sent, alerts, charges, renewals };
}

describe('BillingJob timeline (card + auto-renew)', () => {
  it('expiry-3: reminder email + alert, no charge, no payment', async () => {
    const s = setup();
    const r = await s.run('2027-01-07T08:00:00Z');
    expect(r.reminded).toBe(1);
    expect(s.sent).toHaveLength(1);
    expect(s.sent[0].text).toContain('تلقائيًا');
    expect(s.alerts.map((a) => a.kind)).toEqual(['billing']);
    expect(s.charges()).toHaveLength(0);
    expect(s.renewals()).toHaveLength(0);
    // hourly ticks the same Cairo day do not repeat it
    await s.run('2027-01-07T15:00:00Z');
    expect(s.sent).toHaveLength(1);
  });

  it('expiry day: exactly one renewal charged from the decrypted token, success extends; same-day rerun charges once', async () => {
    const s = setup();
    const r = await s.run('2027-01-10T11:00:00Z');
    expect(r.charged).toBe(1);
    expect(s.charges()).toHaveLength(1);
    expect(s.charges()[0].args).toMatchObject({ cardToken: 'card-token-123', tenantId: T, amountPiasters: 39900n });
    const pay = s.renewals();
    expect(pay).toHaveLength(1);
    expect(pay[0].status).toBe('success');
    expect(s.charges()[0].args).toMatchObject({ paymentId: pay[0].id });
    expect(s.repo.rec.state.status).toBe('active');
    expect(s.repo.rec.state.currentPeriodEnd!.getTime()).toBeGreaterThan(END.getTime());
    await s.run('2027-01-10T12:00:00Z');
    await s.run('2027-01-10T20:00:00Z');
    expect(s.charges()).toHaveLength(1);
  });

  it('failing charge -> past_due + update-payment email; day 3 retry; day 5 final retry + last-day notice; day 6 suspended', async () => {
    const s = setup();
    s.gw.nextChargeResult = { status: 'failed', providerTxnId: 'tx-f', error: 'declined' };
    await s.run('2027-01-10T11:00:00Z');
    expect(s.repo.rec.state.status).toBe('past_due');
    expect(s.sent).toHaveLength(1);
    expect(s.sent[0].subject).toContain('حدّث وسيلة الدفع');
    // rerun same day: no second charge, no second email
    await s.run('2027-01-10T18:00:00Z');
    expect(s.charges()).toHaveLength(1);
    expect(s.sent).toHaveLength(1);

    s.gw.nextChargeResult = { status: 'failed', providerTxnId: 'tx-f3', error: 'declined' };
    const d3 = await s.run('2027-01-13T09:00:00Z');
    expect(d3.retried).toBe(1);
    expect(s.charges()).toHaveLength(2);

    s.gw.nextChargeResult = { status: 'failed', providerTxnId: 'tx-f5', error: 'declined' };
    const d5 = await s.run('2027-01-15T09:00:00Z');
    expect(d5.retried).toBe(1);
    expect(s.charges()).toHaveLength(3);
    expect(s.sent.at(-1)!.subject).toContain('آخر يوم');
    expect(s.repo.rec.state.status).toBe('past_due');

    const d6 = await s.run('2027-01-16T09:00:00Z');
    expect(d6.suspended).toBe(1);
    expect(s.repo.rec.state.status).toBe('suspended');
    expect(s.repo.tenantStatus).toBe('suspended');
    expect(s.sent.at(-1)!.subject).toContain('إيقاف');
    expect(s.charges()).toHaveLength(3);
  });

  it('a retry that succeeds reactivates and sends no last-day notice', async () => {
    const s = setup();
    s.gw.nextChargeResult = { status: 'failed', providerTxnId: 'tx-f', error: 'declined' };
    await s.run('2027-01-10T11:00:00Z');
    s.gw.nextChargeResult = { status: 'success', providerTxnId: 'tx-ok' };
    const sentBefore = s.sent.length;
    await s.run('2027-01-13T09:00:00Z');
    expect(s.repo.rec.state.status).toBe('active');
    expect(s.sent).toHaveLength(sentBefore);
  });
});

describe('BillingJob non-card renewals', () => {
  it('wallet/InstaPay at expiry-3: fresh intention, email carries checkoutUrl, never charged by token', async () => {
    const s = setup({ paymentMethod: 'wallet' }, { card: false });
    await s.run('2027-01-07T08:00:00Z');
    const pays = s.renewals();
    expect(pays).toHaveLength(1);
    expect(pays[0].status).toBe('pending');
    expect(s.sent).toHaveLength(1);
    expect(s.sent[0].text).toContain(`https://fake-gateway.test/checkout/${pays[0].id}`);
    expect(s.sent[0].html).toContain('href="https://fake-gateway.test/checkout/');
    // expiry day with no card: markRenewalFailed, never a token charge
    await s.run('2027-01-10T11:00:00Z');
    expect(s.repo.rec.state.status).toBe('past_due');
    expect(s.charges()).toHaveLength(0);
  });

  it('autoRenew=false with a card on file is not charged', async () => {
    const s = setup({ autoRenew: false });
    await s.run('2027-01-10T11:00:00Z');
    expect(s.charges()).toHaveLength(0);
    expect(s.repo.rec.state.status).toBe('past_due');
  });
});

describe('BillingJob trials, cancel, dry run, isolation', () => {
  const trial: Partial<SubState> = { status: 'trial', currentPeriodEnd: null, trialEndsAt: at('2027-01-04T22:00:00Z'), paymentMethod: null };

  it('trial past its end with no payment -> suspended; tenants.status mirrors', async () => {
    const s = setup(trial, { card: false });
    const r = await s.run('2027-01-05T08:00:00Z');
    expect(r.trialsExpired).toBe(1);
    expect(s.repo.rec.state.status).toBe('suspended');
    expect(s.repo.tenantStatus).toBe('suspended');
  });

  it('trial that has a payment is untouched', async () => {
    const s = setup(trial, { card: false });
    s.store.payments.set('p-old', { id: 'p-old', tenantId: T, subscriptionId: 'sub1', kind: 'initial', planCode: 'basic', interval: 'month', amountEgp: '199.00', status: 'success', providerOrderId: 'o', providerTxnId: 't', createdAt: at('2027-01-01T00:00:00Z'), checkoutUrl: null });
    const r = await s.run('2027-01-05T08:00:00Z');
    expect(r.trialsExpired).toBe(0);
    expect(s.repo.rec.state.status).toBe('trial');
  });

  it('cancelAtPeriodEnd expired -> cancelled and tenants.status mirrors', async () => {
    const s = setup({ cancelAtPeriodEnd: true });
    await s.run('2027-01-10T11:00:00Z');
    expect(s.repo.rec.state.status).toBe('cancelled');
    expect(s.repo.tenantStatus).toBe('cancelled');
    expect(s.charges()).toHaveLength(0);
  });

  it('dryRun returns counts and writes no payments, events, emails or state', async () => {
    const s = setup();
    const r = await s.run('2027-01-10T11:00:00Z', { dryRun: true });
    expect(r.charged).toBe(1);
    expect(s.store.payments.size).toBe(0);
    expect(s.store.events).toHaveLength(0);
    expect(s.charges()).toHaveLength(0);
    expect(s.sent).toHaveLength(0);
    expect(s.repo.saves).toBe(0);
    const t = setup(trial, { card: false });
    expect((await t.run('2027-01-05T08:00:00Z', { dryRun: true })).trialsExpired).toBe(1);
    expect(t.repo.rec.state.status).toBe('trial');
  });

  it('one subscription throwing goes to failed[] and the batch continues', async () => {
    const s = setup({}, { due: ['bad', T] });
    const r = await s.run('2027-01-10T11:00:00Z');
    expect(r.failed).toHaveLength(1);
    expect(r.failed[0]).toContain('bad');
    expect(r.charged).toBe(1);
    expect(r.failed[0]).not.toContain('card-token');
  });
});

describe('BillingJob scheduled downgrade', () => {
  it('charges and applies the scheduled plan price', async () => {
    const s = setup();
    s.repo.scheduled = { planCode: 'basic', interval: 'month' };
    await s.run('2027-01-10T11:00:00Z');
    expect(s.charges()[0].args).toMatchObject({ amountPiasters: 19900n });
    expect(s.repo.rec.state.planCode).toBe('basic');
    expect(s.renewals()[0].planCode).toBe('basic');
  });

  it('usage over the target plan: renews on the current plan, records plan_change_dropped and alerts', async () => {
    const s = setup({}, { students: 300 });
    s.repo.scheduled = { planCode: 'basic', interval: 'month' };
    await s.run('2027-01-10T11:00:00Z');
    expect(s.charges()[0].args).toMatchObject({ amountPiasters: 39900n });
    expect(s.repo.rec.state.planCode).toBe('pro');
    expect(s.repo.events.map((e) => e.type)).toContain('plan_change_dropped');
    expect(s.alerts.some((a) => a.dedupeKey.startsWith('billing|plan_change_dropped'))).toBe(true);
  });
});

describe('BillingJob reconcile', () => {
  const NOW = '2027-01-10T12:00:00Z';
  const P = '22222222-2222-4222-8222-222222222222';
  const row = (over: Partial<PaymentRow>): PaymentRow => ({
    id: P, tenantId: T, subscriptionId: 'sub1', kind: 'initial', planCode: 'basic', interval: 'month', amountEgp: '199.00', status: 'pending',
    providerOrderId: `fake-order-${P}`, providerTxnId: null, createdAt: at(NOW), checkoutUrl: 'https://x/y', ...over,
  });
  const minutesAgo = (m: number) => new Date(at(NOW).getTime() - m * 60_000);

  function withKnown(createdMin: number, over: Partial<PaymentRow> = {}) {
    const s = setup({ status: 'suspended', currentPeriodEnd: null, trialEndsAt: null, paymentMethod: null }, { due: [] });
    s.store.payments.set(P, row({ createdAt: minutesAgo(createdMin), ...over }));
    s.gw.known.set(P, s.gw.parseWebhook(s.gw.webhookFor(P, { success: true, amount: 19900n, txnId: 'tx-rec' })) as never);
    return s;
  }

  it('pending 31 minutes old with a successful gateway answer activates', async () => {
    const s = withKnown(31);
    const r = await s.run(NOW);
    expect(r.reconciled).toBe(1);
    expect(s.store.payments.get(P)!.status).toBe('success');
    expect(s.repo.rec.state.status).toBe('active');
  });

  it('pending 29 minutes old is untouched (gateway not queried)', async () => {
    const s = withKnown(29);
    const r = await s.run(NOW);
    expect(r.reconciled).toBe(0);
    expect(s.store.payments.get(P)!.status).toBe('pending');
    expect(s.gw.calls.filter((c) => c.method === 'queryPayment')).toHaveLength(0);
  });

  it('an already-successful txn is a no-op (no second extension)', async () => {
    const s = withKnown(31);
    await s.run(NOW);
    const end = s.repo.rec.state.currentPeriodEnd;
    const saves = s.repo.saves;
    s.store.payments.set(P, { ...s.store.payments.get(P)!, status: 'pending' });
    const r = await s.run(NOW);
    expect(r.reconciled).toBe(0); // the replayed txn id is a duplicate
    expect(s.repo.rec.state.currentPeriodEnd).toEqual(end);
    expect(s.repo.saves).toBe(saves);
  });

  it('pending with no checkout url older than 2 minutes is failed as checkout_abandoned; younger is left', async () => {
    const s = withKnown(3, { checkoutUrl: null, providerOrderId: null });
    expect((await s.run(NOW)).reconciled).toBe(1);
    expect(s.store.payments.get(P)!.status).toBe('failed');
    expect(s.store.lastError(P)).toBe('checkout_abandoned');
    const y = withKnown(1, { checkoutUrl: null, providerOrderId: null });
    await y.run(NOW);
    expect(y.store.payments.get(P)!.status).toBe('pending');
  });

  it('an unknown payment at the gateway stays pending', async () => {
    const s = withKnown(40);
    s.gw.known.clear();
    expect((await s.run(NOW)).reconciled).toBe(0);
    expect(s.store.payments.get(P)!.status).toBe('pending');
  });
});
