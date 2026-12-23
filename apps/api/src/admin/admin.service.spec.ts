import { AuditService } from '../audit/audit.service';
import { FakeGateway } from '../billing/fake.gateway';
import { MemBillingStore, MemPlans, MemSubRepo, usage } from '../billing/mem-billing.testkit';
import { PaymentSucceededHooks } from '../billing/payment-hooks';
import { ReferralService } from '../billing/referral.service';
import { SubscriptionService } from '../billing/subscription.service';
import { WebhookService } from '../billing/webhook.service';
import { AdminService } from './admin.service';

const T = '11111111-1111-4111-8111-111111111111';
const P = '22222222-2222-4222-8222-222222222222';
const NOW = new Date('2026-12-04T10:00:00Z');

function setup(state: ConstructorParameters<typeof MemSubRepo>[0] = {}, payment: { kind?: 'initial' | 'renewal'; status?: 'pending' | 'success'; orderId?: string | null } = {}) {
  const store = new MemBillingStore();
  const gw = new FakeGateway();
  const repo = new MemSubRepo(state);
  const plans = new MemPlans();
  const subs = new SubscriptionService(repo, usage(10), plans, () => NOW);
  const audited: { action: string; data: Record<string, unknown>; tenantId: string | null }[] = [];
  const audit = { record: async (_t: unknown, e: { action: string; data: Record<string, unknown>; tenantId: string | null }) => { audited.push(e); } } as unknown as AuditService;
  const hooks = new PaymentSucceededHooks();
  const fired: unknown[] = [];
  hooks.register({ onPaymentSucceeded: async (e) => { fired.push(e); } });
  const webhook = new WebhookService(gw, store, subs, audit, hooks, Buffer.alloc(32, 7), () => NOW);
  const resolveHeld = jest.fn();
  const referral = { resolveHeld } as unknown as ReferralService;
  const svc = new AdminService(store, subs, referral, webhook, gw, audit, usage(10), plans);
  store.payments.set(P, {
    id: P, tenantId: T, subscriptionId: 'sub1', kind: payment.kind ?? 'initial', planCode: 'basic', interval: 'month', amountEgp: '199.00',
    status: payment.status ?? 'pending', providerOrderId: payment.orderId === undefined ? `fake-order-${P}` : payment.orderId, providerTxnId: null, createdAt: new Date(NOW.getTime() - 3_600_000), checkoutUrl: null,
  });
  return { store, gw, repo, svc, plans, audited, fired, resolveHeld };
}

describe('grant-months', () => {
  it('requires a non-empty reason and writes the audit row with it', async () => {
    const { svc, audited, repo } = setup({ status: 'active', currentPeriodEnd: new Date('2027-01-01T10:00:00Z') });
    await expect(svc.grantMonths(T, 2, '')).rejects.toMatchObject({ response: { code: 'validation_failed' } });
    await expect(svc.grantMonths(T, 2, '   ')).rejects.toMatchObject({ response: { code: 'validation_failed' } });
    expect(audited).toHaveLength(0);
    const out = await svc.grantMonths(T, 2, 'beta tester');
    expect(out.currentPeriodEnd).toBe(repo.rec.state.currentPeriodEnd!.toISOString());
    expect(repo.rec.state.currentPeriodEnd!.getTime()).toBeGreaterThan(new Date('2027-02-15T00:00:00Z').getTime());
    expect(audited).toMatchObject([{ action: 'admin.months_granted', tenantId: T, data: { reason: 'beta tester', months: 2 } }]);
  });
  it('banks credit months for a tenant that is not active', async () => {
    const { svc, repo } = setup();
    expect((await svc.grantMonths(T, 3, 'goodwill')).creditMonths).toBe(3);
    expect(repo.rec.state.creditMonths).toBe(3);
  });
  it('rejects zero, negative and fractional months', async () => {
    const { svc } = setup();
    for (const m of [0, -1, 1.5]) await expect(svc.grantMonths(T, m, 'x')).rejects.toMatchObject({ response: { code: 'validation_failed' } });
  });
  it('unknown tenant id shape is 404', async () => {
    await expect(setup().svc.grantMonths('nope', 1, 'x')).rejects.toMatchObject({ response: { code: 'tenant_not_found' } });
  });
});

describe('record-payment', () => {
  const pay = { paymentId: '44444444-4444-4444-8444-444444444444', planCode: 'pro' as const, interval: 'month' as const, method: 'cash' as const, reason: 'paid in cash' };
  it('activates a trial, runs the payment hooks once and audits the admin; a repeat changes nothing', async () => {
    const { svc, repo, audited, fired } = setup({ status: 'trial', trialEndsAt: new Date('2026-12-10T22:00:00Z') });
    const out = await svc.recordPayment(T, pay, 'admin-1');
    expect(out).toMatchObject({ outcome: 'recorded', status: 'active', amountEgp: '399.00' });
    const end = repo.rec.state.currentPeriodEnd;
    expect((await svc.recordPayment(T, pay, 'admin-1')).outcome).toBe('noop');
    expect(repo.rec.state.currentPeriodEnd).toEqual(end);
    expect(fired).toHaveLength(1);
    expect(audited).toMatchObject([{ action: 'admin.payment_recorded', actorId: 'admin-1', data: { reason: 'paid in cash', method: 'cash', amountEgp: '399.00' } }]);
  });
  it('refuses a lower plan inside a paid period, and a reused id for another sale', async () => {
    const { svc, audited } = setup({ status: 'active', planCode: 'pro', interval: 'month', currentPeriodEnd: new Date('2027-01-01T00:00:00Z') });
    await expect(svc.recordPayment(T, { ...pay, planCode: 'basic' })).rejects.toMatchObject({ response: { code: 'plan_change_not_allowed' } });
    await svc.recordPayment(T, pay);
    await expect(svc.recordPayment(T, { ...pay, interval: 'year' })).rejects.toMatchObject({ response: { code: 'conflict' } });
    expect(audited).toHaveLength(1);
  });
  it('a deal with one teacher: a hidden plan can be recorded, at its own price', async () => {
    const { svc, plans, repo } = setup({ status: 'trial' });
    plans.set('center', { visible: false, priceMonthEgp: '550.00' });
    expect(await svc.recordPayment(T, { ...pay, planCode: 'center' })).toMatchObject({ outcome: 'recorded', amountEgp: '550.00' });
    expect(repo.summary).toMatchObject({ planCode: 'center', planName: 'سنتر', maxStudents: null });
  });
  it('needs a reason', async () => {
    await expect(setup().svc.recordPayment(T, { ...pay, reason: ' ' })).rejects.toMatchObject({ response: { code: 'validation_failed' } });
  });
});

describe('extend-trial', () => {
  it('rejects 0, negative, fractional and absurd days', async () => {
    const { svc } = setup();
    for (const d of [0, -3, 1.5, 91]) await expect(svc.extendTrial(T, d, 'r')).rejects.toMatchObject({ response: { code: 'validation_failed' } });
  });
  it('a tenant in trial gets the end moved by N Cairo days and an audit row', async () => {
    const { svc, repo, audited } = setup({ status: 'trial', trialEndsAt: new Date('2026-12-10T22:00:00Z') });
    const out = await svc.extendTrial(T, 7, 'asked nicely');
    expect(out.trialEndsAt).toBe('2026-12-17T22:00:00.000Z');
    expect(repo.rec.state.status).toBe('trial');
    expect(audited).toMatchObject([{ action: 'admin.trial_extended', data: { reason: 'asked nicely', days: 7 } }]);
  });
  it('suspended after trial expiry (never paid) goes back to trial ending at the end of the Cairo day N days from today', async () => {
    const { svc, repo } = setup({ status: 'suspended', trialEndsAt: new Date('2026-11-30T22:00:00Z'), currentPeriodEnd: null });
    const out = await svc.extendTrial(T, 14, 'r');
    expect(repo.rec.state.status).toBe('trial');
    expect(out.trialEndsAt).toBe('2026-12-18T22:00:00.000Z'); // end of 2026-12-18 in Cairo (UTC+2)
  });
  it('active, past_due, cancelled and a suspended paid subscription are refused (409) with no audit row', async () => {
    for (const state of [
      { status: 'active' as const, currentPeriodEnd: new Date('2027-01-01T00:00:00Z') },
      { status: 'past_due' as const, currentPeriodEnd: new Date('2026-12-01T00:00:00Z') },
      { status: 'cancelled' as const },
      { status: 'suspended' as const, currentPeriodEnd: new Date('2026-12-01T00:00:00Z') },
    ]) {
      const { svc, audited } = setup(state);
      await expect(svc.extendTrial(T, 5, 'r')).rejects.toMatchObject({ response: { code: 'extend_trial_not_allowed' } });
      expect(audited).toHaveLength(0);
    }
  });
});

describe('suspend / restore', () => {
  it('audits only a real change, with the reason', async () => {
    const { svc, audited } = setup({ status: 'active', currentPeriodEnd: new Date('2027-01-01T00:00:00Z') });
    expect(await svc.suspend(T, 'abuse')).toEqual({ status: 'suspended' });
    await svc.suspend(T, 'again'); // already suspended: no-op
    expect(audited).toMatchObject([{ action: 'admin.tenant_suspended', data: { reason: 'abuse' } }]);
    expect((await svc.restore(T, 'resolved')).status).toBe('active');
    await svc.restore(T, 'again');
    expect(audited.map((a) => a.action)).toEqual(['admin.tenant_suspended', 'admin.tenant_restored']);
  });
});

describe('resolve referral', () => {
  it('requires a reason and delegates once, auditing inside the resolution transaction', async () => {
    const { svc, resolveHeld, audited } = setup();
    await expect(svc.resolveReferral('33333333-3333-4333-8333-333333333333', 'grant', ' ')).rejects.toMatchObject({ response: { code: 'validation_failed' } });
    resolveHeld.mockImplementationOnce(async (_id: string, _d: string, record: (t: unknown, r: unknown) => Promise<void>) => {
      await record({}, { id: 'r1', referrerTenantId: 'A', referredTenantId: 'B' });
      return { status: 'granted', months: 1 };
    });
    const out = await svc.resolveReferral('33333333-3333-4333-8333-333333333333', 'grant', 'verified manually');
    expect(out).toMatchObject({ decision: 'grant', status: 'granted', months: 1 });
    expect(audited).toMatchObject([{ action: 'admin.referral_resolved', tenantId: null, data: { reason: 'verified manually', decision: 'grant', referrerTenantId: 'A', referredTenantId: 'B' } }]);
  });
  it('a second resolve surfaces the 409 from the reward service', async () => {
    const { svc, resolveHeld } = setup();
    resolveHeld.mockRejectedValueOnce(Object.assign(new Error('x'), { response: { code: 'reward_already_resolved' } }));
    await expect(svc.resolveReferral('33333333-3333-4333-8333-333333333333', 'grant', 'r')).rejects.toMatchObject({ response: { code: 'reward_already_resolved' } });
  });
});

describe('reconcile', () => {
  it('a payment that is not pending is a no-op: no gateway call, no audit', async () => {
    const { svc, gw, audited } = setup({}, { status: 'success' });
    expect(await svc.reconcile(P, { reason: 'check' })).toEqual({ outcome: 'noop', paymentStatus: 'success' });
    expect(gw.calls.filter((c) => c.method === 'queryPayment')).toHaveLength(0);
    expect(audited).toHaveLength(0);
  });
  it('unknown payment id is 404', async () => {
    await expect(setup().svc.reconcile('44444444-4444-4444-8444-444444444444', { reason: 'check' })).rejects.toMatchObject({ response: { code: 'payment_not_found' } });
  });
  it('gateway knows the payment: its answer is applied (success activates), the explicit resolution is ignored', async () => {
    const { svc, gw, store, repo, audited } = setup();
    gw.known.set(P, { kind: 'transaction', paymentId: P, providerTxnId: 'g1', providerOrderId: 'o1', success: true, amountPiasters: 19900n, currency: 'EGP', method: 'card', cardToken: null, raw: {} });
    const out = await svc.reconcile(P, { resolution: 'failed', reason: 'ignored' });
    expect(out).toMatchObject({ outcome: 'applied', source: 'gateway', paymentStatus: 'success' });
    expect(store.payments.get(P)!.status).toBe('success');
    expect(repo.rec.state.status).toBe('active');
    expect(audited).toMatchObject([{ action: 'admin.payment_reconciled', data: { source: 'gateway' } }]);
  });
  it('gateway unknown and no resolution: reports unknown, writes nothing', async () => {
    const { svc, store, audited } = setup();
    expect(await svc.reconcile(P, { reason: 'check' })).toEqual({ outcome: 'unknown', paymentStatus: 'pending' });
    expect(store.payments.get(P)!.status).toBe('pending');
    expect(audited).toHaveLength(0);
  });
  it('reason is required on every path: gateway, noop, unknown and explicit resolution', async () => {
    for (const mk of [setup(), setup({}, { status: 'success' })]) {
      for (const reason of [undefined, '', '   ', 'x'.repeat(501)]) {
        await expect(mk.svc.reconcile(P, { reason } as never)).rejects.toMatchObject({ response: { code: 'validation_failed' } });
        await expect(mk.svc.reconcile(P, { resolution: 'success', reason } as never)).rejects.toMatchObject({ response: { code: 'validation_failed' } });
      }
      expect(mk.audited).toHaveLength(0);
    }
  });
  it('the audit row is written inside the money transaction: an audit failure fails the call (nothing audited separately)', async () => {
    const s = setup();
    (s.svc as unknown as { audit: { record: () => Promise<void> } }).audit = { record: async () => { throw new Error('audit down'); } };
    await expect(s.svc.reconcile(P, { resolution: 'success', reason: 'r' })).rejects.toThrow('audit down');
  });
  it('stuck charge: resolution=failed marks it failed and starts dunning on an expired renewal', async () => {
    const { svc, store, repo, audited } = setup({ status: 'active', currentPeriodEnd: new Date('2026-12-01T10:00:00Z') }, { kind: 'renewal', orderId: `charge:${P}` });
    const out = await svc.reconcile(P, { resolution: 'failed', reason: 'bank confirmed decline' });
    expect(out).toMatchObject({ outcome: 'applied', source: 'admin', paymentStatus: 'failed' });
    expect(store.payments.get(P)!.status).toBe('failed');
    expect(repo.rec.state.status).toBe('past_due');
    expect(audited).toMatchObject([{ action: 'admin.payment_reconciled', data: { reason: 'bank confirmed decline', source: 'admin', resolution: 'failed' } }]);
  });
  it('stuck charge: resolution=success activates exactly once; repeating it changes nothing (hook fires once)', async () => {
    const { svc, store, repo, fired } = setup({ status: 'active', currentPeriodEnd: new Date('2026-12-01T10:00:00Z') }, { kind: 'renewal', orderId: `charge:${P}` });
    const out = await svc.reconcile(P, { resolution: 'success', reason: 'bank statement shows the charge' });
    expect(out).toMatchObject({ outcome: 'applied', source: 'admin', paymentStatus: 'success' });
    expect(store.payments.get(P)!.status).toBe('success');
    const end = repo.rec.state.currentPeriodEnd;
    expect(end!.getTime()).toBeGreaterThan(NOW.getTime());
    const saves = repo.saves;
    expect(await svc.reconcile(P, { resolution: 'success', reason: 'again' })).toEqual({ outcome: 'noop', paymentStatus: 'success' });
    expect(repo.rec.state.currentPeriodEnd).toEqual(end);
    expect(repo.saves).toBe(saves);
    expect(fired).toHaveLength(1);
  });
  it('concurrent double success resolution still activates once (idempotency gate)', async () => {
    const { svc, repo, fired, audited } = setup({}, { orderId: null });
    await Promise.all([svc.reconcile(P, { resolution: 'success', reason: 'a' }), svc.reconcile(P, { resolution: 'success', reason: 'b' })]);
    expect(repo.rec.state.status).toBe('active');
    expect(fired).toHaveLength(1);
    expect(audited).toHaveLength(1); // the duplicate loser writes no audit row
  });
});

describe('reason is mandatory on suspend, restore, extend-trial', () => {
  it.each([undefined, '', '  ', 'x'.repeat(501)])('rejects reason %j with 400 and writes nothing', async (reason) => {
    const { svc, audited, repo } = setup({ status: 'active', currentPeriodEnd: new Date('2027-01-01T00:00:00Z') });
    await expect(svc.suspend(T, reason as never)).rejects.toMatchObject({ response: { code: 'validation_failed' } });
    await expect(svc.restore(T, reason as never)).rejects.toMatchObject({ response: { code: 'validation_failed' } });
    await expect(svc.extendTrial(T, 3, reason as never)).rejects.toMatchObject({ response: { code: 'validation_failed' } });
    expect(audited).toHaveLength(0);
    expect(repo.rec.state.status).toBe('active');
  });
});
