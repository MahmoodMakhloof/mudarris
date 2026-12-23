import type { AccessClaims } from '../auth/tokens';
import { CheckoutService, PENDING_REUSE_MS } from './checkout.service';
import { ClosedGateway } from './closed.gateway';
import { FakeGateway } from './fake.gateway';
import { MemBillingStore, MemPlans, MemSubRepo, usage } from './mem-billing.testkit';
import { SubscriptionService } from './subscription.service';

const T = '11111111-1111-4111-8111-111111111111';
const owner: AccessClaims = { sub: 'u1', tid: T, role: 'owner', perms: [] };
const NOW = new Date('2026-12-04T10:00:00Z');

function setup(state: ConstructorParameters<typeof MemSubRepo>[0] = {}, u = usage(10)) {
  const store = new MemBillingStore();
  let clock = NOW;
  store.clock = () => clock;
  const gw = new FakeGateway();
  const repo = new MemSubRepo(state);
  const plans = new MemPlans();
  const subs = new SubscriptionService(repo, u, plans, () => clock);
  const svc = new CheckoutService(store, gw, subs, u, plans, () => clock);
  return { store, gw, svc, plans, tick: (ms: number) => { clock = new Date(clock.getTime() + ms); } };
}

describe('CheckoutService', () => {
  it('basic/year stamps a pending 1990.00 payment and gives the gateway 199000n', async () => {
    const { store, gw, svc } = setup();
    const r = await svc.start(owner, { planCode: 'basic', interval: 'year' });
    const p = store.payments.get(r.paymentId)!;
    expect(p).toMatchObject({ status: 'pending', amountEgp: '1990.00', planCode: 'basic', interval: 'year', kind: 'initial', tenantId: T });
    const call = gw.calls.find((c) => c.method === 'createIntention')!.args as { amountPiasters: bigint; email: string };
    expect(call.amountPiasters).toBe(199000n);
    expect(call.email).toBe('owner@example.com');
    expect(r.checkoutUrl).toContain(r.paymentId);
    // The intention id is stored as the provider order id until the callback brings the real one.
    expect(p.providerOrderId).toBe(`fake-order-${r.paymentId}`);
  });

  it('ignores a client-sent amount (strict schema rejects it)', async () => {
    const { svc, store } = setup();
    await expect(svc.start(owner, { planCode: 'basic', interval: 'month', amount: 1 } as never)).rejects.toMatchObject({ status: 400 });
    expect(store.payments.size).toBe(0);
  });

  it('non-owner gets 403 forbidden', async () => {
    const { svc } = setup();
    await expect(svc.start({ ...owner, role: 'cashier' }, { planCode: 'basic', interval: 'month' })).rejects.toMatchObject({ status: 403 });
  });

  it('a double tap within 30 minutes returns the same pending payment and link', async () => {
    const { store, gw, svc, tick } = setup();
    const a = await svc.start(owner, { planCode: 'pro', interval: 'month' });
    tick(PENDING_REUSE_MS - 1000);
    const b = await svc.start(owner, { planCode: 'pro', interval: 'month' });
    expect(b).toEqual(a);
    expect(store.payments.size).toBe(1);
    expect(gw.calls.filter((c) => c.method === 'createIntention')).toHaveLength(1);
  });

  it('after 30 minutes a new pending payment is created', async () => {
    const { store, svc, tick } = setup();
    const a = await svc.start(owner, { planCode: 'pro', interval: 'month' });
    tick(PENDING_REUSE_MS + 1000);
    const b = await svc.start(owner, { planCode: 'pro', interval: 'month' });
    expect(b.paymentId).not.toBe(a.paymentId);
    expect(store.payments.size).toBe(2);
  });

  it('a price change: the next checkout costs the new price; a link already open keeps its own', async () => {
    const { store, svc, plans } = setup();
    const a = await svc.start(owner, { planCode: 'pro', interval: 'month' });
    plans.set('pro', { priceMonthEgp: '450.00' });
    const b = await svc.start(owner, { planCode: 'pro', interval: 'month' });
    expect(b.paymentId).not.toBe(a.paymentId);
    expect([store.payments.get(a.paymentId)!.amountEgp, store.payments.get(b.paymentId)!.amountEgp]).toEqual(['399.00', '450.00']);
  });

  it('a hidden plan: only the teacher who already paid for it can renew it; an unknown one is 404', async () => {
    const mine = setup({ status: 'active', planCode: 'basic', currentPeriodEnd: new Date('2027-01-01T00:00:00Z') });
    mine.plans.set('basic', { visible: false });
    expect(mine.store.payments.get((await mine.svc.start(owner, { planCode: 'basic', interval: 'month' })).paymentId)!.kind).toBe('renewal');
    const other = setup();
    other.plans.set('basic', { visible: false });
    await expect(other.svc.start(owner, { planCode: 'basic', interval: 'month' })).rejects.toMatchObject({ status: 409, response: { code: 'plan_not_available' } });
    await expect(other.svc.start(owner, { planCode: 'gone', interval: 'month' })).rejects.toMatchObject({ status: 404, response: { code: 'plan_not_found' } });
    expect(other.store.payments.size).toBe(0);
  });

  it('an upgrade while active creates kind=upgrade', async () => {
    const { store, svc } = setup({ status: 'active', planCode: 'basic', interval: 'month', currentPeriodEnd: new Date('2027-01-01T00:00:00Z') });
    const r = await svc.start(owner, { planCode: 'pro', interval: 'month' });
    expect(store.payments.get(r.paymentId)!.kind).toBe('upgrade');
  });

  it('is refused with plan_change_blocked when target limits are below current usage', async () => {
    const { svc, store } = setup({}, usage(130));
    await expect(svc.start(owner, { planCode: 'basic', interval: 'month' })).rejects.toMatchObject({ status: 409, response: { code: 'plan_change_blocked' } });
    expect(store.payments.size).toBe(0);
  });

  it('payments closed (BILLING_GATEWAY=off): 503 payments_closed for the owner, and nothing is written', async () => {
    const store = new MemBillingStore();
    const u = usage(10);
    const subs = new SubscriptionService(new MemSubRepo({}), u, new MemPlans(), () => NOW);
    const svc = new CheckoutService(store, new ClosedGateway(), subs, u, new MemPlans(), () => NOW);
    await expect(svc.start(owner, { planCode: 'basic', interval: 'month' })).rejects.toMatchObject({ status: 503, response: { code: 'payments_closed' } });
    expect(store.payments.size).toBe(0);
    // still owner-only first: an assistant learns nothing about the gateway
    await expect(svc.start({ ...owner, role: 'cashier' }, { planCode: 'basic', interval: 'month' })).rejects.toMatchObject({ status: 403 });
  });

  it('a gateway failure marks the payment failed and answers 502', async () => {
    const { svc, store, gw } = setup();
    gw.createIntention = async () => { throw new Error('boom'); };
    await expect(svc.start(owner, { planCode: 'basic', interval: 'month' })).rejects.toMatchObject({ status: 502 });
    expect([...store.payments.values()][0].status).toBe('failed');
  });

  it('concurrent double tap (race): serialised by the tenant lock, one row, one intention, second gets 409 or the same link', async () => {
    const { store, gw, svc } = setup();
    const results = await Promise.allSettled([
      svc.start(owner, { planCode: 'pro', interval: 'month' }),
      svc.start(owner, { planCode: 'pro', interval: 'month' }),
    ]);
    expect(store.lockCalls).toBe(2);
    expect(store.payments.size).toBe(1);
    expect(gw.calls.filter((c) => c.method === 'createIntention')).toHaveLength(1);
    const ok = results.filter((r) => r.status === 'fulfilled');
    const bad = results.filter((r) => r.status === 'rejected') as PromiseRejectedResult[];
    expect(ok.length).toBeGreaterThanOrEqual(1);
    for (const b of bad) expect(b.reason).toMatchObject({ status: 409, response: { code: 'checkout_in_progress' } });
    const ids = new Set((ok as PromiseFulfilledResult<{ paymentId: string }>[]).map((r) => r.value.paymentId));
    expect(ids.size).toBe(1);
  });

  it('a pending row without a link is never reused (in progress), even sequentially', async () => {
    const { store, svc } = setup();
    await store.insertPayment({} as never, { id: 'p-inflight', tenantId: T, subscriptionId: 'sub1', kind: 'initial', planCode: 'pro', interval: 'month', amountEgp: '399.00', checkoutUrl: null });
    await expect(svc.start(owner, { planCode: 'pro', interval: 'month' })).rejects.toMatchObject({ status: 409, response: { code: 'checkout_in_progress' } });
  });
});
