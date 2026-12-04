import type { AccessClaims } from '../auth/tokens';
import { CheckoutService, PENDING_REUSE_MS } from './checkout.service';
import { FakeGateway } from './fake.gateway';
import { MemBillingStore, MemSubRepo, usage } from './mem-billing.testkit';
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
  const subs = new SubscriptionService(repo, u, () => clock);
  const svc = new CheckoutService(store, gw, subs, u, () => clock);
  return { store, gw, svc, tick: (ms: number) => { clock = new Date(clock.getTime() + ms); } };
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

  it('a gateway failure marks the payment failed and answers 502', async () => {
    const { svc, store, gw } = setup();
    gw.createIntention = async () => { throw new Error('boom'); };
    await expect(svc.start(owner, { planCode: 'basic', interval: 'month' })).rejects.toMatchObject({ status: 502 });
    expect([...store.payments.values()][0].status).toBe('failed');
  });
});
