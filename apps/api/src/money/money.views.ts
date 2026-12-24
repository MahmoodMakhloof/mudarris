import { type Selectable, sql, type Transaction } from 'kysely';
import { formatMoney, maxMoney, parseMoney } from '../common/money';
import type { BillingCalendarTable, DB, InvoiceAdjustmentsTable, InvoicesTable, MoneyConflictsTable, PaymentEventsTable, StudentCreditsTable } from '../db/schema';

const iso = (d: Date | null): string | null => (d ? d.toISOString() : null);

// ---- invoices ------------------------------------------------------------------------

export const INVOICE_COLUMNS = [
  'id', 'student_id', 'month', 'group_id', 'mode', 'session_count', 'pricing', 'gross', 'discount', 'adjustments_total', 'net',
  'collected', 'overpaid', 'status', 'last_reopen_ts', 'origin', 'cancelled_at', 'cancel_reason', 'updated_at',
] as const;

/** `date` columns read as YYYY-MM-DD text, never a JS Date. */
const issuedOn = sql<string>`to_char(issued_on, 'YYYY-MM-DD')`.as('issued_on');
const dueOn = sql<string>`to_char(due_on, 'YYYY-MM-DD')`.as('due_on');

type InvoiceRow = Selectable<Pick<InvoicesTable, (typeof INVOICE_COLUMNS)[number]>> & { issued_on: string; due_on: string };

/**
 * The invoice as the feed (and later REST) carries it. `remaining` is derived; per-event
 * `counted` is derived by clients as `effectiveTs >= lastReopenTs`.
 */
export function invoiceView(r: InvoiceRow) {
  const cancelled = r.status === 'cancelled';
  return {
    id: r.id,
    studentId: r.student_id,
    month: r.month,
    groupId: r.group_id,
    mode: r.mode,
    sessionCount: r.session_count,
    pricing: r.pricing,
    gross: r.gross,
    discount: r.discount,
    adjustmentsTotal: r.adjustments_total,
    net: r.net,
    collected: r.collected,
    overpaid: r.overpaid,
    remaining: cancelled ? '0.00' : formatMoney(maxMoney(0n, parseMoney(r.net) - parseMoney(r.collected))),
    status: r.status,
    lastReopenTs: iso(r.last_reopen_ts),
    issuedOn: r.issued_on,
    dueOn: r.due_on,
    origin: r.origin,
    cancelledAt: iso(r.cancelled_at),
    cancelReason: r.cancel_reason,
    updatedAt: r.updated_at.toISOString(),
  };
}
export type InvoiceView = ReturnType<typeof invoiceView>;

export async function loadInvoiceViews(trx: Transaction<DB>, ids: string[]): Promise<InvoiceView[]> {
  if (!ids.length) return [];
  const rows = await trx.selectFrom('invoices').select(INVOICE_COLUMNS).select([issuedOn, dueOn]).where('id', 'in', ids).execute();
  return rows.map(invoiceView);
}

// ---- payment events ------------------------------------------------------------------

export const PAYMENT_EVENT_COLUMNS = [
  'id', 'student_id', 'invoice_id', 'month', 'kind', 'amount', 'method', 'note', 'seen_collected', 'seen_event_ids', 'restores_event_id',
  'client_ts', 'effective_ts', 'received_at', 'actor_id',
] as const;

export function paymentEventView(r: Selectable<Pick<PaymentEventsTable, (typeof PAYMENT_EVENT_COLUMNS)[number]>>) {
  return {
    id: r.id,
    studentId: r.student_id,
    invoiceId: r.invoice_id,
    month: r.month,
    kind: r.kind,
    amount: r.amount,
    method: r.method,
    note: r.note,
    seenCollected: r.seen_collected,
    /** Reopen only (R13): the event ids its device saw. */
    seenEventIds: r.seen_event_ids,
    /** Restore only (method 'restore', R13): the voided payment event it re-adds. */
    restoresEventId: r.restores_event_id,
    clientTs: r.client_ts.toISOString(),
    effectiveTs: r.effective_ts.toISOString(),
    receivedAt: r.received_at.toISOString(),
    actorId: r.actor_id,
  };
}
export type PaymentEventView = ReturnType<typeof paymentEventView>;

export async function loadPaymentEventViews(trx: Transaction<DB>, ids: string[]): Promise<PaymentEventView[]> {
  if (!ids.length) return [];
  const rows = await trx.selectFrom('payment_events').select(PAYMENT_EVENT_COLUMNS).where('id', 'in', ids).execute();
  return rows.map(paymentEventView);
}

// ---- student credits -----------------------------------------------------------------

export function studentCreditView(r: Selectable<Pick<StudentCreditsTable, 'student_id' | 'balance'>>) {
  return { studentId: r.student_id, balance: r.balance };
}
export type StudentCreditView = ReturnType<typeof studentCreditView>;

export async function loadStudentCreditViews(trx: Transaction<DB>, studentIds: string[]): Promise<StudentCreditView[]> {
  if (!studentIds.length) return [];
  const rows = await trx.selectFrom('student_credits').select(['student_id', 'balance']).where('student_id', 'in', studentIds).execute();
  return rows.map(studentCreditView);
}

// ---- money conflicts -----------------------------------------------------------------

export const MONEY_CONFLICT_COLUMNS = [
  'id', 'student_id', 'invoice_id', 'kind', 'amount', 'payment_event_id', 'status', 'resolution', 'resolved_by', 'resolved_at', 'acknowledged_amount',
  'event_ids', 'acknowledged_event_ids', 'created_at',
] as const;

export function moneyConflictView(r: Selectable<Pick<MoneyConflictsTable, (typeof MONEY_CONFLICT_COLUMNS)[number]>>) {
  return {
    id: r.id,
    studentId: r.student_id,
    invoiceId: r.invoice_id,
    kind: r.kind,
    amount: r.amount,
    paymentEventId: r.payment_event_id,
    status: r.status,
    resolution: r.resolution,
    resolvedBy: r.resolved_by,
    resolvedAt: iso(r.resolved_at),
    acknowledgedAmount: r.acknowledged_amount,
    /** voided_payment only (R13): the payment event ids the conflict covers (amount = their sum). */
    eventIds: r.event_ids,
    /** voided_payment only (R13): the event ids staff acknowledged. */
    acknowledgedEventIds: r.acknowledged_event_ids,
    createdAt: r.created_at.toISOString(),
  };
}
export type MoneyConflictView = ReturnType<typeof moneyConflictView>;

export async function loadMoneyConflictViews(trx: Transaction<DB>, ids: string[]): Promise<MoneyConflictView[]> {
  if (!ids.length) return [];
  const rows = await trx.selectFrom('money_conflicts').select(MONEY_CONFLICT_COLUMNS).where('id', 'in', ids).execute();
  return rows.map(moneyConflictView);
}

// ---- billing calendar ----------------------------------------------------------------

export function calendarView(r: Selectable<Pick<BillingCalendarTable, 'id' | 'month' | 'percent'>>) {
  return { id: r.id, month: r.month, percent: r.percent };
}
export type CalendarView = ReturnType<typeof calendarView>;

export async function loadCalendarViews(trx: Transaction<DB>, ids: string[]): Promise<CalendarView[]> {
  if (!ids.length) return [];
  const rows = await trx.selectFrom('billing_calendar').select(['id', 'month', 'percent']).where('id', 'in', ids).execute();
  return rows.map(calendarView);
}

// ---- invoice adjustments -------------------------------------------------------------

export const INVOICE_ADJUSTMENT_COLUMNS = [
  'id', 'invoice_id', 'student_id', 'month', 'kind', 'delta', 'proposed_gross', 'proposed_discount', 'reason', 'note', 'title', 'status',
  'created_by', 'decided_by', 'decided_at', 'created_at',
] as const;

export function invoiceAdjustmentView(r: Selectable<Pick<InvoiceAdjustmentsTable, (typeof INVOICE_ADJUSTMENT_COLUMNS)[number]>>) {
  return {
    id: r.id,
    invoiceId: r.invoice_id,
    studentId: r.student_id,
    month: r.month,
    kind: r.kind,
    delta: r.delta,
    proposedGross: r.proposed_gross,
    proposedDiscount: r.proposed_discount,
    reason: r.reason,
    note: r.note,
    title: r.title,
    status: r.status,
    createdBy: r.created_by,
    decidedBy: r.decided_by,
    decidedAt: iso(r.decided_at),
    createdAt: r.created_at.toISOString(),
  };
}
export type InvoiceAdjustmentView = ReturnType<typeof invoiceAdjustmentView>;

export async function loadInvoiceAdjustmentViews(trx: Transaction<DB>, ids: string[]): Promise<InvoiceAdjustmentView[]> {
  if (!ids.length) return [];
  const rows = await trx.selectFrom('invoice_adjustments').select(INVOICE_ADJUSTMENT_COLUMNS).where('id', 'in', ids).execute();
  return rows.map(invoiceAdjustmentView);
}
