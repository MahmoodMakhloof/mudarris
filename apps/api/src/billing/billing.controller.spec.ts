import type { Transaction } from 'kysely';
import type { DB } from '../db/schema';
import type { AccessClaims } from '../auth/tokens';
import { BillingController } from './billing.controller';
import type { BillingReadRepo, PaymentView } from './billing-read.repo';
import type { BillingStore } from './billing.store';
import { ClosedGateway } from './closed.gateway';
import { FakeGateway } from './fake.gateway';
import { PlanLimitsService } from './plan-limits.service';
import { MemPlans } from './mem-billing.testkit';
import type { SubState } from './subscription-machine';
import { SubscriptionService, type SubRecord, type SubscriptionRepo, type UsageCounter } from './subscription.service';
import type { OnboardingService } from './onboarding.service';

const T = '11111111-1111-4111-8111-111111111111';
const NOW = new Date('2026-12-04T10:00:00Z');
const trx = {} as Transaction<DB>;
const TOKEN = 'ENCRYPTED-PROVIDER-TOKEN-xyz';

class MemRepo implements SubscriptionRepo {
  async lockSeq() { /* no-op */ }
  rec: SubRecord;
  constructor(state: Partial<SubState>) {
    this.rec = {
      id: 'sub1',
      priceEgp: '199.00',
      state: {
        status: 'active', planCode: 'basic', interval: 'month', trialEndsAt: null, currentPeriodEnd: new Date('2026-12-06T10:00:00Z'),
        pastDueSince: null, autoRenew: false, cancelAtPeriodEnd: false, creditMonths: 0, paymentMethod: 'card', ...state,
      },
    };
  }
  async load() { return this.rec; }
  async save(_t: unknown, _tenant: string, state: SubState) { this.rec = { ...this.rec, state }; }
  async setTenantStatus() {}
  async writeSummary() {}
  async addEvent() {}
  async scheduledChange() { return null; }
}

function make(state: Partial<SubState>, role: AccessClaims['role'], opts: { card?: boolean; closed?: boolean } = {}) {
  const repo = new MemRepo(state);
  const counter: UsageCounter = { count: async () => ({ students: 7, assistants: 1 }) };
  const plans = new MemPlans();
  const subs = new SubscriptionService(repo, counter, plans, () => NOW);
  const limits = new PlanLimitsService(subs, counter, plans);
  const payments: PaymentView[] = [
    { id: 'p2', kind: 'renewal', planCode: 'basic', planName: 'أساسي', interval: 'month', amountEgp: '199.00', status: 'success', method: 'card', createdAt: '2026-12-01T00:00:00.000Z', paidAt: '2026-12-01T00:01:00.000Z' },
    { id: 'p1', kind: 'initial', planCode: 'basic', planName: 'أساسي', interval: 'month', amountEgp: '199.00', status: 'success', method: 'card', createdAt: '2026-11-01T00:00:00.000Z', paidAt: null },
  ];
  const read: BillingReadRepo = {
    payments: async () => payments,
    cardDisplay: async () => (opts.card === false ? null : { last4: '4242', brand: 'visa' }),
  };
  const used: string[] = [];
  const store = {
    tenant: (_t: string, fn: (x: Transaction<DB>) => Promise<unknown>) => { used.push('tenant'); return fn(trx); },
    anon: (fn: (x: Transaction<DB>) => Promise<unknown>) => { used.push('anon'); return fn(trx); },
    // Tenant request paths must never run under the platform RLS bypass.
    forTenant: () => { throw new Error('forTenant (platform bypass) used on a tenant request path'); },
    platform: () => { throw new Error('platform bypass used on a tenant request path'); },
  } as unknown as BillingStore;
  const onboarding = { checklist: async () => [{ key: 'group_created', reachedAt: null }] } as unknown as OnboardingService;
  const c = new BillingController(store, read, subs, limits, onboarding, plans, () => NOW, opts.closed ? new ClosedGateway() : new FakeGateway());
  return { c, repo, plans, used, actor: { tid: T, role } as AccessClaims };
}

describe('BillingController', () => {
  it('assistant gets the subscription without a card key', async () => {
    const { c, actor } = make({}, 'assistant');
    const v = (await c.subscription({ user: actor })) as Record<string, unknown>;
    expect('card' in v).toBe(false);
    expect(v.usage).toEqual({ students: 7, assistants: 1 });
    expect(v.limits).toEqual({ maxStudents: 120, maxAssistants: 1 });
  });

  it('owner gets last4 and the JSON never mentions the token', async () => {
    const { c, actor } = make({}, 'owner');
    const v = await c.subscription({ user: actor });
    expect((v as { card: { last4: string } }).card.last4).toBe('4242');
    const json = JSON.stringify(v);
    expect(json).not.toContain(TOKEN);
    expect(json).not.toContain('provider_token');
  });

  it('says whether anybody can pay yet, where the app would ask him to', async () => {
    const open = make({}, 'owner');
    expect(await open.c.subscription({ user: open.actor })).toMatchObject({ paymentsOpen: true });
    expect(await open.c.onboardingChecklist({ user: open.actor })).toMatchObject({ paymentsOpen: true });
    const closed = make({}, 'owner', { closed: true });
    expect(await closed.c.subscription({ user: closed.actor })).toMatchObject({ paymentsOpen: false });
    expect(await closed.c.onboardingChecklist({ user: closed.actor })).toMatchObject({ paymentsOpen: false });
  });

  it('daysLeft counts Cairo days (now + 2 days = 2)', async () => {
    const { c, actor } = make({ currentPeriodEnd: new Date(NOW.getTime() + 2 * 86_400_000) }, 'owner');
    expect(((await c.subscription({ user: actor })) as { daysLeft: number }).daysLeft).toBe(2);
  });

  it('daysLeft is never negative and uses trialEndsAt on trial', async () => {
    const expired = make({ currentPeriodEnd: new Date('2026-12-01T10:00:00Z') }, 'owner');
    expect(((await expired.c.subscription({ user: expired.actor })) as { daysLeft: number }).daysLeft).toBe(0);
    const trial = make({ status: 'trial', currentPeriodEnd: null, trialEndsAt: new Date('2026-12-10T10:00:00Z') }, 'owner');
    expect(((await trial.c.subscription({ user: trial.actor })) as { daysLeft: number }).daysLeft).toBe(6);
  });

  it('plans: basic/pro/center with prices and null maxStudents for center', async () => {
    const { c, used } = make({}, 'owner');
    const { plans, trial, pricesPublic } = await c.plans();
    expect(used).toEqual(['anon']);
    expect(plans.map((p) => p.code)).toEqual(['basic', 'pro', 'center']);
    expect(plans.map((p) => p.priceMonthEgp)).toEqual(['199.00', '399.00', '699.00']);
    expect(plans[2]!.maxStudents).toBeNull();
    expect(Object.keys(plans[0]!).sort()).toEqual(['code', 'maxAssistants', 'maxStudents', 'nameAr', 'priceMonthEgp', 'priceYearEgp', 'recommended', 'tagline']);
    expect(plans.filter((p) => p.recommended).map((p) => p.code)).toEqual(['pro']);
    expect({ trial, pricesPublic }).toEqual({ trial: { days: 30, planName: 'محترف' }, pricesPublic: false });
  });

  it('plans follow the admin: a new price reorders them, a hidden plan is gone, a trial on it names no plan', async () => {
    const { c, plans } = make({}, 'owner');
    plans.set('basic', { priceMonthEgp: '900.00', priceYearEgp: '9000.00', nameAr: 'مميز' });
    plans.set('pro', { visible: false });
    plans.conf = { trialDays: 14, trialPlanCode: 'pro', pricesPublic: true };
    const r = await c.plans();
    expect(r.plans.map((p) => p.nameAr)).toEqual(['خبير', 'مميز']);
    expect(r).toMatchObject({ trial: { days: 14, planName: null }, pricesPublic: true });
  });

  it('the subscription names the plan as the admin named it, hidden or not', async () => {
    const { c, plans, actor } = make({}, 'owner');
    plans.set('basic', { nameAr: 'البداية', visible: false, maxStudents: 90 });
    expect(await c.subscription({ user: actor })).toMatchObject({ planCode: 'basic', planName: 'البداية', limits: { maxStudents: 90, maxAssistants: 1 } });
  });

  it('payments: owner only, no raw', async () => {
    const owner = make({}, 'owner');
    const { payments } = await owner.c.payments({ user: owner.actor });
    expect(payments[0]!.id).toBe('p2');
    expect(JSON.stringify(payments)).not.toContain('raw');
    const asst = make({}, 'assistant');
    await expect(asst.c.payments({ user: asst.actor })).rejects.toMatchObject({ status: 403 });
  });

  it('onboarding returns the checklist', async () => {
    const { c, actor } = make({}, 'assistant');
    expect(await c.onboardingChecklist({ user: actor })).toEqual({ items: [{ key: 'group_created', reachedAt: null }], paymentsOpen: true });
  });

  it('auto-renew true without a card is 409 no_saved_card; with a card it persists', async () => {
    const no = make({}, 'owner', { card: false });
    await expect(no.c.autoRenew({ user: no.actor }, { enabled: true })).rejects.toMatchObject({ status: 409, response: { code: 'no_saved_card' } });
    const yes = make({}, 'owner');
    const v = (await yes.c.autoRenew({ user: yes.actor }, { enabled: true })) as { autoRenew: boolean };
    expect(v.autoRenew).toBe(true);
    expect(yes.repo.rec.state.autoRenew).toBe(true);
  });

  it('auto-renew false works without a card; body is strict', async () => {
    const { c, actor } = make({ autoRenew: true }, 'owner', { card: false });
    expect(((await c.autoRenew({ user: actor }, { enabled: false })) as { autoRenew: boolean }).autoRenew).toBe(false);
    await expect(c.autoRenew({ user: actor }, { enabled: true, extra: 1 })).rejects.toMatchObject({ status: 400 });
    await expect(c.autoRenew({ user: actor }, { enabled: 'yes' })).rejects.toMatchObject({ status: 400 });
  });

  it('cancel sets the flag, tenant stays active; resume clears it', async () => {
    const { c, repo, actor } = make({}, 'owner');
    const v = (await c.cancel({ user: actor }, {})) as { cancelAtPeriodEnd: boolean; status: string };
    expect(v.cancelAtPeriodEnd).toBe(true);
    expect(v.status).toBe('active');
    expect(repo.rec.state.cancelAtPeriodEnd).toBe(true);
    const r = (await c.resume({ user: actor }, {})) as { cancelAtPeriodEnd: boolean };
    expect(r.cancelAtPeriodEnd).toBe(false);
  });

  it('cancel on a suspended tenant is a no-op 200', async () => {
    const { c, repo, actor } = make({ status: 'suspended' }, 'owner');
    const v = (await c.cancel({ user: actor }, undefined)) as { status: string; cancelAtPeriodEnd: boolean };
    expect(v.status).toBe('suspended');
    expect(v.cancelAtPeriodEnd).toBe(false);
    expect(repo.rec.state.cancelAtPeriodEnd).toBe(false);
  });

  it('mutations are 403 forbidden for non-owners', async () => {
    const { c, actor } = make({}, 'cashier');
    for (const call of [() => c.autoRenew({ user: actor }, { enabled: false }), () => c.cancel({ user: actor }, {}), () => c.resume({ user: actor }, {})]) {
      await expect(call()).rejects.toMatchObject({ status: 403, response: { code: 'forbidden' } });
    }
  });
});
