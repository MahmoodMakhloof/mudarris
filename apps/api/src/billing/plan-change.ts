import { apiError } from '../common/api-error';
import type { PaymentRow } from './billing.store';
import { PLANS, type BillingInterval, type PlanCode } from './plans';
import type { SubState } from './subscription-machine';

const RANK: Record<PlanCode, number> = { basic: 0, pro: 1, center: 2 };

/** Limits are students and assistants only; a plan below current usage cannot be bought (409 `plan_change_blocked`). */
export function assertPlanFits(planCode: PlanCode, usage: { students: number; assistants: number }): void {
  const limits = PLANS[planCode];
  if ((limits.maxStudents !== null && usage.students > limits.maxStudents) || usage.assistants > limits.maxAssistants) {
    throw apiError(409, 'plan_change_blocked');
  }
}

/**
 * What a payment for this plan means in the tenant's current state. A lower plan inside a paid period is refused
 * (409 `plan_change_not_allowed`): downgrades wait for the period to end. Shared by the teacher's checkout and the
 * payments an admin records by hand, so both follow one rule.
 */
export function paymentKind(state: SubState, planCode: PlanCode, interval: BillingInterval): PaymentRow['kind'] {
  if (state.status === 'past_due') return 'renewal';
  if (state.status !== 'active') return 'initial';
  if (RANK[planCode] < RANK[state.planCode]) throw apiError(409, 'plan_change_not_allowed');
  const higher = RANK[planCode] > RANK[state.planCode] || (planCode === state.planCode && state.interval === 'month' && interval === 'year');
  return higher ? 'upgrade' : 'renewal';
}
