import { isValidIsoDate } from '../common/dates';
import { maxMoney, minMoney, sumMoney } from '../common/money';

/**
 * Pure invoice ledger derivation (spec §5, SYNC_ARCHITECTURE §3.3). The invoice state is a
 * function of its net and the SET of its events, never of their arrival order:
 * - A reopen at `effectiveTs = R` voids every payment/credit with `effectiveTs < R`.
 * - Only the latest reopen matters; payments at or after it count.
 * - Payments among themselves are commutative (sums).
 */
export type LedgerEvent = {
  id: string;
  kind: 'payment' | 'credit' | 'reopen';
  amount: bigint | null;
  effectiveTs: Date;
  /** Reopen only: the `collected` the reopening device showed (what it knowingly voided). */
  seenCollected?: bigint | null;
  /** Payment only: a money_conflict.resolve restore_payment event (method 'restore'), not new cash. */
  restore?: boolean;
};
export type InvoiceStatus = 'pending' | 'partial' | 'paid' | 'cancelled';

export interface InvoiceState {
  collected: bigint;
  overpaid: bigint;
  status: InvoiceStatus;
  lastReopenTs: Date | null;
  countedIds: string[];
}

const isMoneyEvent = (e: LedgerEvent): boolean => e.kind === 'payment' || e.kind === 'credit';

function amountOf(e: LedgerEvent): bigint {
  if (e.amount == null) throw new Error(`Ledger ${e.kind} event ${e.id} has no amount`);
  return e.amount;
}

/** Epoch ms of a ledger timestamp; an invalid Date is a corrupt ledger (it would silently compare false). */
function msOf(d: Date, what: string): number {
  const ms = d instanceof Date ? d.getTime() : NaN;
  if (Number.isNaN(ms)) throw new Error(`Ledger ${what} has an invalid timestamp`);
  return ms;
}

function assertValidTimestamps(events: LedgerEvent[]): void {
  for (const e of events) msOf(e.effectiveTs, `${e.kind} event ${e.id}`);
}

export function deriveInvoiceState(net: bigint, cancelled: boolean, events: LedgerEvent[]): InvoiceState {
  assertValidTimestamps(events);
  let lastReopenMs: number | null = null;
  for (const e of events) {
    if (e.kind === 'reopen' && (lastReopenMs === null || e.effectiveTs.getTime() > lastReopenMs)) lastReopenMs = e.effectiveTs.getTime();
  }

  const counted = events.filter((e) => isMoneyEvent(e) && (lastReopenMs === null || e.effectiveTs.getTime() >= lastReopenMs));
  const collected = sumMoney(counted.map(amountOf));
  const due = cancelled ? 0n : net;
  const overpaid = maxMoney(0n, collected - due);
  const status: InvoiceStatus = cancelled ? 'cancelled' : collected >= due ? 'paid' : collected > 0n ? 'partial' : 'pending';

  return {
    collected,
    overpaid,
    status,
    lastReopenTs: lastReopenMs === null ? null : new Date(lastReopenMs),
    countedIds: counted.map((e) => e.id).sort(),
  };
}

/** Amount a new reopen at `reopenTs` voids: what counted before it (since `priorLastReopenTs`) and is older than it. */
export function voidedBy(reopenTs: Date, events: LedgerEvent[], priorLastReopenTs: Date | null): bigint {
  assertValidTimestamps(events);
  const r = msOf(reopenTs, 'reopen');
  const prior = priorLastReopenTs ? msOf(priorLastReopenTs, 'prior reopen') : null;
  return sumMoney(
    events
      .filter((e) => isMoneyEvent(e) && e.effectiveTs.getTime() < r && (prior === null || e.effectiveTs.getTime() >= prior))
      .map(amountOf),
  );
}

/**
 * The `voided_payment` conflict amount of an invoice (R7, ruling R12): payment cash voided by
 * reopens whose devices never saw it, minus what restore_payment already re-added.
 *
 * Reopens are taken in (effectiveTs, id) order; reopen R_i voids the events in [R_{i-1}, R_i):
 * payment cash P_i (restore events included: a restored payment voided again is cash voided
 * again) and credits C_i. It saw `seenCollected` s_i of them. The unseen part is attributed to
 * cash first (the safe side for money) but never exceeds the cash, because a voided credit is
 * not lost money: it simply returns to the student's credit balance.
 *   unseenCash = Σ_i min(P_i, max(0, P_i + C_i − s_i))
 *   amount     = max(0, unseenCash − Σ restore events (counted or not))
 * Every restore event offsets unseen cash once: if a later reopen voids it unseen, it is
 * counted again in that reopen's window (it needs restoring again); if that reopen saw it,
 * nothing changes. A pure function of the event SET, so every arrival order gives the same
 * amount. A late payment older than a reopen lands in that reopen's window and raises it.
 */
export function unseenVoided(events: LedgerEvent[]): bigint {
  assertValidTimestamps(events);
  const reopens = events
    .filter((e) => e.kind === 'reopen')
    .sort((a, b) => a.effectiveTs.getTime() - b.effectiveTs.getTime() || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
  let prev: number | null = null;
  let unseenCash = 0n;
  for (const r of reopens) {
    if (r.seenCollected == null) throw new Error(`Ledger reopen event ${r.id} has no seenCollected`);
    const end = r.effectiveTs.getTime();
    const inWindow = events.filter((e) => isMoneyEvent(e) && e.effectiveTs.getTime() < end && (prev === null || e.effectiveTs.getTime() >= prev));
    const cash = sumMoney(inWindow.filter((e) => e.kind === 'payment').map(amountOf));
    const credits = sumMoney(inWindow.filter((e) => e.kind === 'credit').map(amountOf));
    unseenCash += minMoney(cash, maxMoney(0n, cash + credits - r.seenCollected));
    prev = end;
  }
  const restored = sumMoney(events.filter((e) => e.kind === 'payment' && e.restore).map(amountOf));
  return maxMoney(0n, unseenCash - restored);
}

/** Day number (days since epoch) of a YYYY-MM-DD calendar date. */
const dayNumber = (date: string): number => {
  if (!isValidIsoDate(date)) throw new Error(`displayStatus: malformed date ${JSON.stringify(String(date).slice(0, 20))}`);
  return Date.UTC(Number(date.slice(0, 4)), Number(date.slice(5, 7)) - 1, Number(date.slice(8, 10))) / 86_400_000;
};

/** Overdue is never stored: pending/partial after `dueOn + graceDays` (tenant-local dates). */
export function displayStatus(status: InvoiceStatus, dueOn: string, graceDays: number, today: string): InvoiceStatus | 'overdue' {
  const due = dayNumber(dueOn);
  const now = dayNumber(today);
  if (status !== 'pending' && status !== 'partial') return status;
  return now > due + graceDays ? 'overdue' : status;
}
