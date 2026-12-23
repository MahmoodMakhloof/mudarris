import { SEEDED_PLANS } from './mem-billing.testkit';
import { assertPlanFits, assertPlanForSale, paymentKind } from './plan-change';
import { comparePlans, exceedsLimits, newPlanCode, PLAN_CODE_RE, priceOf, type Plan } from './plans';
import type { SubState } from './subscription-machine';

const [basic, pro, center] = SEEDED_PLANS;
const state = (o: Partial<SubState> = {}): SubState => ({
  status: 'active', planCode: 'pro', interval: 'month', trialEndsAt: null, currentPeriodEnd: new Date('2027-01-01T00:00:00Z'),
  pastDueSince: null, autoRenew: true, cancelAtPeriodEnd: false, creditMonths: 0, paymentMethod: null, ...o,
});
const code = (fn: () => unknown) => { try { fn(); return null; } catch (e) { return (e as { response: { code: string } }).response.code; } };

describe('plans', () => {
  it('a plan has a monthly and a yearly price', () => {
    expect([priceOf(basic, 'month'), priceOf(pro, 'year')]).toEqual(['199.00', '3990.00']);
  });
  it('lower and higher mean the monthly price', () => {
    expect([comparePlans(basic, pro), comparePlans(center, pro), comparePlans(pro, { ...pro, code: 'x' })]).toEqual([-1, 1, 0]);
  });
  it('limits: null means no student limit; being exactly at a limit is fine', () => {
    expect(exceedsLimits(basic, { students: 120, assistants: 1 })).toBe(false);
    expect(exceedsLimits(basic, { students: 121, assistants: 0 })).toBe(true);
    expect(exceedsLimits(basic, { students: 0, assistants: 2 })).toBe(true);
    expect(exceedsLimits(center, { students: 100_000, assistants: 15 })).toBe(false);
  });
  it('a new plan gets a random id the database accepts', () => {
    const codes = Array.from({ length: 50 }, newPlanCode);
    expect(new Set(codes).size).toBe(50);
    for (const c of codes) expect(c).toMatch(PLAN_CODE_RE);
  });
});

describe('what a payment for a plan means', () => {
  it('trial, suspended and cancelled start fresh; past_due renews', () => {
    for (const status of ['trial', 'suspended', 'cancelled'] as const) expect(paymentKind(state({ status }), pro, basic, 'month')).toBe('initial');
    expect(paymentKind(state({ status: 'past_due' }), pro, basic, 'month')).toBe('renewal');
  });
  it('inside a paid period: same plan renews, month to year and a higher plan upgrade, a lower one waits', () => {
    expect(paymentKind(state(), pro, pro, 'month')).toBe('renewal');
    expect(paymentKind(state(), pro, pro, 'year')).toBe('upgrade');
    expect(paymentKind(state(), pro, center, 'month')).toBe('upgrade');
    expect(code(() => paymentKind(state(), pro, basic, 'month'))).toBe('plan_change_not_allowed');
  });
  it('another plan at the same price is a change of plan, not a second payment for this one', () => {
    expect(paymentKind(state(), pro, { ...pro, code: 'p_twin' }, 'month')).toBe('upgrade');
  });
  it('usage above the plan blocks it', () => {
    expect(code(() => assertPlanFits(basic, { students: 121, assistants: 0 }))).toBe('plan_change_blocked');
  });
  it('a hidden plan is only for whoever already paid for it', () => {
    const hidden: Plan = { ...pro, visible: false };
    expect(code(() => assertPlanForSale(state(), hidden))).toBeNull();
    expect(code(() => assertPlanForSale(state({ planCode: 'basic' }), hidden))).toBe('plan_not_available');
    // A trial was never bought, so its plan is not theirs to renew.
    expect(code(() => assertPlanForSale(state({ status: 'trial', currentPeriodEnd: null }), hidden))).toBe('plan_not_available');
  });
});
