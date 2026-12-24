import { Logger } from '@nestjs/common';
import { formatMoney, maxMoney, minMoney, parseMoney, sumMoney } from '../../common/money';
import { displayStatus, type InvoiceStatus } from '../../money/ledger';

export interface FamilyInvoiceView {
  id: string;
  month: string;
  /** displayStatus at tenant today. */
  status: 'pending' | 'partial' | 'paid' | 'cancelled' | 'overdue';
  mode: 'monthly' | 'per_session';
  sessionCount: number | null;
  gross: string;
  discount: string;
  adjustmentsTotal: string;
  /** What was added to the month under a name (a booklet, a book), oldest first; its sum is inside adjustmentsTotal. */
  extras: { title: string; amount: string }[];
  net: string;
  /** min(collected, amount due); the excess is credit, shown in creditBalance. */
  paid: string;
  /** cancelled → '0.00'. */
  remaining: string;
  dueOn: string;
  /** dueOn + graceDays: the last day before overdue. */
  payBy: string;
  cancelReason: 'manual' | 'holiday' | 'no_sessions' | null;
}

export interface FamilyPaymentView {
  /** The counted event id (restore: the restore event's id). */
  id: string;
  kind: 'payment' | 'credit_applied' | 'refund';
  /** null for refunds. */
  month: string | null;
  amount: string;
  /** restore → the restored event's method; credit_applied / refund → null. */
  method: 'cash' | 'instapay' | 'wallet' | 'other' | null;
  /** Tenant-local date of effective_ts (restore → the restored event's). */
  paidOn: string;
}

/** A phone wallet, and an InstaPay address, mobile or link. */
export interface PayTo {
  wallet: string | null;
  instapay: string | null;
}

export interface FamilyMoneyView {
  today: string;
  /** student_credits.balance; '0.00' when no row (may be negative: shown as is). */
  creditBalance: string;
  /** How many more classes the credit covers; null when the student does not pay by the class. */
  classesLeft: number | null;
  /** Σ remaining of live invoices that are overdue/pending/partial with month <= current month. */
  outstandingTotal: string;
  /** Where the teacher takes transfers; null when he named nothing. Either of the two may be null. */
  payTo: PayTo | null;
  /** All months, newest first. */
  invoices: FamilyInvoiceView[];
  /** Counted only, newest first. */
  payments: FamilyPaymentView[];
}

/** An invoice row as the family money loader reads it (dates as YYYY-MM-DD text). */
export interface MoneyInvoiceRow {
  id: string;
  month: string;
  status: InvoiceStatus;
  mode: 'monthly' | 'per_session';
  session_count: number | null;
  gross: string;
  discount: string;
  adjustments_total: string;
  net: string;
  collected: string;
  due_on: string;
  /** due_on + grace_days, computed in SQL. */
  pay_by: string;
  cancel_reason: 'manual' | 'holiday' | 'no_sessions' | null;
  /** The adjustments with a title that still stand, oldest first. */
  extras: { title: string; amount: string }[];
}

/** Every payment event of the student (voided ones too: a restore needs its original's method and date). */
export interface MoneyEventRow {
  id: string;
  kind: 'payment' | 'credit' | 'reopen' | 'refund';
  month: string | null;
  amount: string | null;
  method: 'cash' | 'instapay' | 'wallet' | 'other' | 'restore' | null;
  restores_event_id: string | null;
  /**
   * The ledger's client rule, evaluated in SQL: payment/credit with
   * effective_ts >= coalesce(invoice.last_reopen_ts, '-infinity'); refunds always true; reopens false.
   */
  counted: boolean;
  /** Tenant-local date of effective_ts. */
  paid_on: string;
  /** effective_ts as sortable UTC text with microseconds (never a JS Date: ms precision would lose ties). */
  ts: string;
}

const KIND = { payment: 'payment', credit: 'credit_applied', refund: 'refund' } as const;

/**
 * Follows restore pointers to the original payment (a restore can itself be voided and restored).
 * A broken chain (missing original, cycle) is fail-soft: the event's own method and date are used and a warning is logged.
 */
function rootOf(e: MoneyEventRow, byId: Map<string, MoneyEventRow>): MoneyEventRow {
  let cur = e;
  for (let hops = 0; cur.method === 'restore' && cur.restores_event_id; hops++) {
    const next = byId.get(cur.restores_event_id);
    if (!next || hops > byId.size) return broken(e);
    cur = next;
  }
  return cur.method === 'restore' ? broken(e) : cur;
}

const logger = new Logger('FamilyMoney');
function broken(e: MoneyEventRow): MoneyEventRow {
  logger.warn(`Restore event ${e.id} has a broken restore chain; using its own method and date`);
  return { ...e, method: 'other' };
}

export function familyMoneyView(input: {
  today: string;
  currentMonth: string;
  graceDays: number;
  creditBalance: string | null;
  /** What one more class costs him, for who pays by the class. */
  classPrice: bigint | null;
  payTo: PayTo | null;
  invoices: MoneyInvoiceRow[];
  events: MoneyEventRow[];
}): FamilyMoneyView {
  const invoices = [...input.invoices]
    .sort((a, b) => (a.month < b.month ? 1 : a.month > b.month ? -1 : 0))
    .map((r): FamilyInvoiceView => {
      const cancelled = r.status === 'cancelled';
      const due = cancelled ? 0n : parseMoney(r.net);
      const collected = parseMoney(r.collected);
      return {
        id: r.id,
        month: r.month,
        status: displayStatus(r.status, r.due_on, input.graceDays, input.today),
        mode: r.mode,
        sessionCount: r.session_count,
        gross: r.gross,
        discount: r.discount,
        adjustmentsTotal: r.adjustments_total,
        extras: r.extras,
        net: r.net,
        paid: formatMoney(maxMoney(0n, minMoney(collected, due))),
        remaining: formatMoney(maxMoney(0n, due - collected)),
        dueOn: r.due_on,
        payBy: r.pay_by,
        cancelReason: r.cancel_reason,
      };
    });
  const outstanding = sumMoney(
    invoices
      .filter((i) => (i.status === 'overdue' || i.status === 'pending' || i.status === 'partial') && i.month <= input.currentMonth)
      .map((i) => parseMoney(i.remaining)),
  );

  const byId = new Map(input.events.map((e) => [e.id, e]));
  const payments = input.events
    .filter((e) => e.counted && e.kind !== 'reopen' && e.amount !== null)
    .map((e) => {
      const root = e.kind === 'payment' ? rootOf(e, byId) : e;
      const view: FamilyPaymentView = {
        id: e.id,
        kind: KIND[e.kind as keyof typeof KIND],
        month: e.kind === 'refund' ? null : e.month,
        amount: e.amount as string,
        method: e.kind === 'payment' ? (root.method as FamilyPaymentView['method']) : null,
        paidOn: root.paid_on,
      };
      return { view, ts: root.ts };
    })
    // Newest first by the shown moment (a restore sits at its original's time), then id.
    .sort((a, b) => (a.ts === b.ts ? (a.view.id < b.view.id ? -1 : 1) : a.ts < b.ts ? 1 : -1))
    .map((p) => p.view);

  const credit = parseMoney(input.creditBalance ?? '0.00');
  return {
    today: input.today,
    creditBalance: formatMoney(credit),
    classesLeft: input.classPrice === null ? null : Number(maxMoney(0n, credit) / input.classPrice),
    outstandingTotal: formatMoney(outstanding),
    payTo: input.payTo,
    invoices,
    payments,
  };
}
