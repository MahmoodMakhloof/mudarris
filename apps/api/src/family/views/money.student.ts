/** Keys that carry an amount; a student-scope response contains none of them at any depth. */
export const AMOUNT_KEYS = [
  'amount', 'gross', 'discount', 'adjustmentsTotal', 'net', 'collected', 'paid', 'remaining', 'overpaid', 'balance', 'creditBalance',
  'outstanding', 'outstandingTotal', 'price', 'pricePerMonth', 'pricePerSession', 'customMonthlyFee', 'fee',
] as const;

export type SubscriptionState = 'overdue' | 'due' | 'paid' | 'none';
/** The only money-derived thing a student-scope device ever sees: no amount, just whether to remind the parent. */
export interface FamilySubscriptionView {
  state: SubscriptionState;
  month: string | null;
}

type DisplayStatus = 'pending' | 'partial' | 'paid' | 'cancelled' | 'overdue';

/**
 * Badawy `subscriptionOf`, ported. `status` is the displayStatus at tenant today.
 * - the earliest overdue month → overdue;
 * - else the earliest unpaid (pending/partial) month up to the current month → due (a past month
 *   still inside its grace window is owed now, just not late yet);
 * - else any paid invoice → paid (month = the current month's invoice, else the latest paid);
 * - no live invoice, or only future-month unpaid ones → none.
 * Cancelled invoices are ignored; a future-month unpaid invoice (prepay window) never makes it due.
 */
export function subscriptionOf(invoices: { month: string; status: DisplayStatus }[], currentMonth: string): FamilySubscriptionView {
  const live = invoices.filter((i) => i.status !== 'cancelled');
  if (live.length === 0) return { state: 'none', month: null };
  const asc = [...live].sort((a, b) => (a.month < b.month ? -1 : a.month > b.month ? 1 : 0));
  const overdue = asc.find((i) => i.status === 'overdue');
  if (overdue) return { state: 'overdue', month: overdue.month };
  const due = asc.find((i) => (i.status === 'pending' || i.status === 'partial') && i.month <= currentMonth);
  if (due) return { state: 'due', month: due.month };
  // Only paid or future-month unpaid invoices remain. Nothing paid yet (prepay window only) → none, not "paid".
  const paid = asc.filter((i) => i.status === 'paid');
  if (paid.length === 0) return { state: 'none', month: null };
  const current = paid.find((i) => i.month === currentMonth);
  return { state: 'paid', month: current?.month ?? paid[paid.length - 1].month };
}
