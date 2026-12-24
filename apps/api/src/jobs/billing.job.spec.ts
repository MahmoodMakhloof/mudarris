import { AuditService } from '../audit/audit.service';
import { encryptToken } from '../billing/card-crypto';
import { FakeGateway } from '../billing/fake.gateway';
import { MemBillingStore, MemPlans, MemSubRepo, usage, type MemCard } from '../billing/mem-billing.testkit';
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
  const plans = new MemPlans();
  const subs = new SubscriptionService(repo, usage(o.students ?? 10), plans, () => nowRef);
  const audit = { record: async () => undefined } as unknown as AuditService;
  const webhook = new WebhookService(gw, store, subs, audit, new PaymentSucceededHooks(), KEY, () => nowRef);
  const alerts: { kind: string; title: string; dedupeKey: string }[] = [];
  const notifications = { enqueue: async (_t: unknown, _tenant: string, n: { kind: string; rendered: { title: string }; dedupeKey: string }) => { alerts.push({ kind: n.kind, title: n.rendered.title, dedupeKey: n.dedupeKey }); return { id: 'n', deliveries: 0 }; } } as unknown as NotificationService;
  const sent: EmailMessage[] = [];
  const job = new BillingJob(store, gw, repo, usage(o.students ?? 10), subs, webhook, notifications, { delivers: true, send: async (m) => { sent.push(m); } }, KEY, plans);
  const run = (iso: string, opts?: { dryRun?: boolean }) => {
    nowRef = at(iso);
    store.clock = () => nowRef;
    return job.runOnce(nowRef, opts);
  };
  const charges = () => gw.calls.filter((c) => c.method === 'chargeToken');
  const renewals = () => [...store.payments.values()].filter((p) => p.kind === 'renewal');
  return { store, gw, repo, plans, job, webhook, run, sent, alerts, charges, renewals };
}

describe('BillingJob timeline (card + auto-renew)', () => {
  it('expiry-3: reminder email + alert, no charge, no payment', async () => {
    const s = setup();
    const r = await s.run('2027-01-07T08:00:00Z');
    expect(r.reminded).toBe(1);
    expect(s.sent).toHaveLength(1);
    expect(s.sent[0].text).toContain('هيتخصم لوحده');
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
    expect(s.sent.at(-1)!.subject).toContain('وقف مؤقتًا');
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

describe('BillingJob and a price the admin changes', () => {
  it('nobody is charged an amount other than the one the reminder said; the renewal after that has the new price', async () => {
    const s = setup();
    await s.run('2027-01-07T08:00:00Z');
    expect(s.sent[0].text).toContain('399.00');
    s.plans.set('pro', { priceMonthEgp: '450.00', nameAr: 'محترف بلس' });
    await s.run('2027-01-10T11:00:00Z');
    expect(s.charges()[0].args).toMatchObject({ amountPiasters: 39900n });
    expect(s.repo.rec.priceEgp).toBe('399.00');
    await s.run('2027-02-07T08:00:00Z');
    expect(s.sent.at(-1)!.text).toContain('450.00');
    expect(s.sent.at(-1)!.text).toContain('محترف بلس');
    s.gw.nextChargeResult = { ...s.gw.nextChargeResult, providerTxnId: 'fake-charge-2' }; // the fake repeats one id
    await s.run('2027-02-10T11:00:00Z');
    expect(s.charges().at(-1)!.args).toMatchObject({ amountPiasters: 45000n });
    expect(s.repo.rec.priceEgp).toBe('450.00');
  });
  it('a price changed before the reminder is the one the reminder says', async () => {
    const s = setup();
    s.plans.set('pro', { priceMonthEgp: '450.00' });
    await s.run('2027-01-07T08:00:00Z');
    expect(s.sent[0].text).toContain('450.00');
  });
  it('a hidden plan keeps renewing for whoever is on it', async () => {
    const s = setup();
    s.plans.set('pro', { visible: false });
    await s.run('2027-01-10T11:00:00Z');
    expect(s.charges()).toHaveLength(1);
    expect(s.repo.rec.state).toMatchObject({ status: 'active', planCode: 'pro' });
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
    expect(s.store.events.map((e) => e.type)).toContain('plan_change_dropped');
    expect(s.alerts.some((a) => a.dedupeKey.startsWith('billing|plan_change_dropped'))).toBe(true);
  });
});

describe('BillingJob renewal plan resolution for links', () => {
  it('wallet teacher with a scheduled downgrade gets a link at the downgrade price, and paying it applies the downgrade', async () => {
    const s = setup({ paymentMethod: 'wallet' }, { card: false });
    s.repo.scheduled = { planCode: 'basic', interval: 'month' };
    await s.run('2027-01-07T08:00:00Z');
    const p = s.renewals()[0];
    expect(p.planCode).toBe('basic');
    expect(p.amountEgp).toBe('199.00');
    const create = s.gw.calls.find((c) => c.method === 'createIntention')!;
    expect(create.args).toMatchObject({ amountPiasters: 19900n, planCode: 'basic' });
    expect(s.sent[0].text).toContain('199.00');
    // paying the link applies the scheduled plan
    await s.webhook.handle(s.gw.webhookFor(p.id, { success: true, amount: 19900n }), {}, {});
    expect(s.repo.rec.state.planCode).toBe('basic');
    expect(s.repo.rec.state.status).toBe('active');
  });

  it('wallet teacher whose usage exceeds the downgrade target keeps the current plan price; dropped recorded once per period', async () => {
    const s = setup({ paymentMethod: 'wallet' }, { card: false, students: 300 });
    s.repo.scheduled = { planCode: 'basic', interval: 'month' };
    await s.run('2027-01-07T08:00:00Z');
    expect(s.renewals()[0].planCode).toBe('pro');
    expect(s.renewals()[0].amountEgp).toBe('399.00');
    await s.run('2027-01-10T11:00:00Z'); // expiry day, no card: update-payment link also at the current plan
    await s.run('2027-01-13T09:00:00Z');
    expect(s.store.events.filter((e) => e.type === 'plan_change_dropped')).toHaveLength(1);
    expect(s.alerts.filter((a) => a.dedupeKey.startsWith('billing|plan_change_dropped'))).toHaveLength(1);
    expect([...s.store.payments.values()].every((p) => p.planCode === 'pro')).toBe(true);
  });

  it('the update-payment link after a failed day-0 charge uses the scheduled downgrade price', async () => {
    const s = setup({}, { card: false });
    s.repo.scheduled = { planCode: 'basic', interval: 'month' };
    await s.run('2027-01-10T11:00:00Z');
    expect(s.renewals().every((p) => p.planCode === 'basic')).toBe(true);
    expect(s.renewals().length).toBeGreaterThan(0);
  });
});

describe('BillingJob in-flight charge guard', () => {
  it('chargeToken throws -> next day no second charge, alert event; once reconcile settles the row as failed a later retry charges', async () => {
    const s = setup();
    s.gw.chargeToken = async (i) => { s.gw.calls.push({ method: 'chargeToken', args: i }); throw new Error('timeout'); };
    const r1 = await s.run('2027-01-10T11:00:00Z');
    expect(r1.failed).toHaveLength(1);
    expect(s.charges()).toHaveLength(1);
    const old = s.renewals()[0];
    expect(old.status).toBe('pending');
    expect(old.providerOrderId).toBe(`charge:${old.id}`);

    await s.run('2027-01-11T09:00:00Z');
    expect(s.charges()).toHaveLength(1);
    expect(s.store.events.filter((e) => e.type === 'admin_alert' && e.payload.reason === 'charge_in_flight')).toHaveLength(1);
    await s.run('2027-01-11T15:00:00Z');
    expect(s.store.events.filter((e) => e.type === 'admin_alert')).toHaveLength(1);

    // the gateway now says the old charge failed: reconcile settles it, state goes past_due (day 0 = 01-13)
    s.gw.known.set(old.id, s.gw.parseWebhook(s.gw.webhookFor(old.id, { success: false, amount: 39900n, txnId: 'tx-old-f' })) as never);
    s.gw.chargeToken = async (i) => { s.gw.calls.push({ method: 'chargeToken', args: i }); return { status: 'failed', providerTxnId: 'tx-n', error: 'declined' }; };
    await s.run('2027-01-13T09:00:00Z');
    expect(s.store.payments.get(old.id)!.status).toBe('failed');
    expect(s.repo.rec.state.status).toBe('past_due');
    await s.run('2027-01-16T09:00:00Z'); // day 3 retry
    expect(s.charges()).toHaveLength(2);
  });
});

describe('BillingJob unknown charge outcome (final I4)', () => {
  it('leaves the payment pending with the charge marker, no failure, no dunning; the guard blocks the next day', async () => {
    const s = setup();
    s.gw.nextChargeResult = { status: 'unknown', providerTxnId: null, error: 'timeout' };
    await s.run('2027-01-10T11:00:00Z');
    const p = s.renewals()[0];
    expect(p.status).toBe('pending');
    expect(p.providerOrderId).toBe(`charge:${p.id}`);
    expect(s.repo.rec.state.status).toBe('active'); // not past_due: nothing was declined
    expect(s.sent).toHaveLength(0);
    await s.run('2027-01-11T09:00:00Z');
    expect(s.charges()).toHaveLength(1); // no second charge for the same period
    // reconcile later learns it succeeded
    s.gw.known.set(p.id, s.gw.parseWebhook(s.gw.webhookFor(p.id, { success: true, amount: 39900n, txnId: 'tx-late' })) as never);
    await s.run('2027-01-11T12:00:00Z');
    expect(s.store.payments.get(p.id)!.status).toBe('success');
    expect(s.repo.rec.state.currentPeriodEnd!.getTime()).toBeGreaterThan(END.getTime());
  });
});

describe('BillingJob charge setup failures still progress dunning (final I5)', () => {
  it('missing BILLING_ENC_KEY: row failed, past_due, update-payment mail, admin alert; grace then suspension happen', async () => {
    const s = setup();
    (s.job as unknown as { encKey: Buffer | null }).encKey = null;
    const r = await s.run('2027-01-10T11:00:00Z');
    expect(r.failed).toHaveLength(0);
    expect(s.charges()).toHaveLength(0);
    expect(s.renewals()[0].status).toBe('failed');
    expect(s.repo.rec.state.status).toBe('past_due');
    expect(s.sent[0].subject).toContain('حدّث وسيلة الدفع');
    expect(s.store.events.some((e) => e.type === 'admin_alert' && e.payload.reason === 'billing_not_configured')).toBe(true);
    const d6 = await s.run('2027-01-16T09:00:00Z');
    expect(d6.suspended).toBe(1);
    expect(s.repo.rec.state.status).toBe('suspended');
  });

  it('undecryptable card token: past_due, staff alert asks to re-add the card', async () => {
    const s = setup();
    s.store.cards[0].token = 'not-a-valid-blob';
    const r = await s.run('2027-01-10T11:00:00Z');
    expect(r.failed).toHaveLength(0);
    expect(s.charges()).toHaveLength(0);
    expect(s.repo.rec.state.status).toBe('past_due');
    expect(s.alerts.some((a) => a.dedupeKey.startsWith('billing|card_unusable'))).toBe(true);
    expect(s.store.events.some((e) => e.type === 'admin_alert' && e.payload.reason === 'card_undecryptable')).toBe(true);
  });

  it('an abandoned renewal row (crash before any link or charge) still moves an expired subscription to past_due', async () => {
    const s = setup({}, { due: [] });
    s.store.payments.set('ab', { id: 'ab', tenantId: T, subscriptionId: 'sub1', kind: 'renewal', planCode: 'pro', interval: 'month', amountEgp: '399.00', status: 'pending', providerOrderId: null, providerTxnId: null, createdAt: at('2027-01-10T10:30:00Z'), checkoutUrl: null });
    await s.run('2027-01-10T11:00:00Z');
    expect(s.store.payments.get('ab')!.status).toBe('failed');
    expect(s.repo.rec.state.status).toBe('past_due');
  });
});

describe('BillingJob in-flight guard never ages out', () => {
  it('a pending charge 4 days old still blocks and raises a daily charge_unresolved alert', async () => {
    const s = setup();
    s.store.payments.set('old', { id: 'old', tenantId: T, subscriptionId: 'sub1', kind: 'renewal', planCode: 'pro', interval: 'month', amountEgp: '399.00', status: 'pending', providerOrderId: 'charge:old', providerTxnId: null, createdAt: at('2027-01-06T10:00:00Z'), checkoutUrl: null });
    await s.run('2027-01-10T11:00:00Z');
    await s.run('2027-01-10T15:00:00Z');
    expect(s.charges()).toHaveLength(0);
    expect(s.store.events.filter((e) => e.type === 'admin_alert' && e.payload.reason === 'charge_unresolved')).toHaveLength(1);
  });
});

describe('BillingJob day-3 reminder and reconcile ordering', () => {
  it('day-3 failed retry also sends the payment-failed reminder', async () => {
    const s = setup();
    s.gw.nextChargeResult = { status: 'failed', providerTxnId: 'tx-f', error: 'declined' };
    await s.run('2027-01-10T11:00:00Z');
    const before = s.sent.length;
    await s.run('2027-01-13T09:00:00Z');
    expect(s.sent).toHaveLength(before + 1);
    expect(s.sent.at(-1)!.subject).toContain('حدّث وسيلة الدفع');
  });

  it('a payment the gateway does not know is not re-queried within the hour, so newer rows are reached', async () => {
    const s = setup({ status: 'suspended', currentPeriodEnd: null, trialEndsAt: null, paymentMethod: null }, { due: [] });
    const mk = (id: string, minAgo: number): PaymentRow => ({ id, tenantId: T, subscriptionId: 'sub1', kind: 'initial', planCode: 'basic', interval: 'month', amountEgp: '199.00', status: 'pending', providerOrderId: `o-${id}`, providerTxnId: null, createdAt: new Date(at('2027-01-10T12:00:00Z').getTime() - minAgo * 60_000), checkoutUrl: 'https://x/y' });
    s.store.payments.set('old', mk('old', 90));
    await s.run('2027-01-10T12:00:00Z');
    await s.run('2027-01-10T12:10:00Z');
    expect(s.gw.calls.filter((c) => c.method === 'queryPayment' && c.args === 'old')).toHaveLength(1);
    await s.run('2027-01-10T13:10:00Z');
    expect(s.gw.calls.filter((c) => c.method === 'queryPayment' && c.args === 'old')).toHaveLength(2);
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
