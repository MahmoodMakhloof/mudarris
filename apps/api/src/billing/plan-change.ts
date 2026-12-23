import { apiError } from '../common/api-error';
import type { PaymentRow } from './billing.store';
import { comparePlans, exceedsLimits, type BillingInterval, type Plan } from './plans';
import type { SubState } from './subscription-machine';

/** Limits are students and assistants only; a plan below current usage cannot be bought (409 `plan_change_blocked`). */
export function assertPlanFits(plan: Plan, usage: { students: number; assistants: number }): void {
  if (exceedsLimits(plan, usage)) throw apiError(409, 'plan_change_blocked');
}

/**
 * A hidden plan is not for sale; whoever already paid for it keeps renewing it (409 `plan_not_available` for anyone
 * else). The teacher's checkout only: an admin may record a payment on a hidden plan (a deal made with one teacher).
 */
export function assertPlanForSale(state: SubState, plan: Plan): void {
  if (!plan.visible && !(state.planCode === plan.code && state.currentPeriodEnd)) throw apiError(409, 'plan_not_available');
}

/**
 * What a payment for `target` means in the tenant's current state. A lower (cheaper) plan inside a paid period is refused
 * (409 `plan_change_not_allowed`): downgrades wait for the period to end. Any other plan is an upgrade that starts
 * now. Shared by the teacher's checkout and the payments an admin records by hand, so both follow one rule.
 */
export function paymentKind(state: SubState, current: Plan, target: Plan, interval: BillingInterval): PaymentRow['kind'] {
  if (state.status === 'past_due') return 'renewal';
  if (state.status !== 'active') return 'initial';
  if (target.code !== current.code) {
    if (comparePlans(target, current) < 0) throw apiError(409, 'plan_change_not_allowed');
    return 'upgrade';
  }
  return state.interval === 'month' && interval === 'year' ? 'upgrade' : 'renewal';
}
