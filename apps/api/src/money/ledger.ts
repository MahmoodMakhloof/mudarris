import { isValidIsoDate } from '../common/dates';
import { maxMoney, sumMoney } from '../common/money';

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
  /** Reopen only (R13): ids of the counted events the reopening device showed (what it knowingly voided). */
  seenEventIds?: readonly string[] | null;
  /** Restore payment only (method 'restore', R13): the voided payment event it re-adds. */
  restoresEventId?: string | null;
  /** Who took it (payment) or undid it (reopen). */
  actorId?: string;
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

export function deriveInvoiceState(net: bigint, cancelled: boolean, input: LedgerEvent[]): InvoiceState {
  assertValidTimestamps(input);
  const events = withDerivedReopenTs(input);
  const lastReopenMs = latestReopenMs(events);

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

/**
 * Whether the counted payments were taken by more than one person: then what is over the sum may be the same month collected twice.
 * One person who takes more than what is asked knows it, and that is money in advance. A payment put back counts for whoever took it.
 */
export function collectedByTwo(events: LedgerEvent[], countedIds: readonly string[]): boolean {
  const byId = new Map(events.map((e) => [e.id, e]));
  const takers = new Set<string>();
  for (const id of countedIds) {
    let e = byId.get(id);
    if (e?.kind !== 'payment') continue;
    for (let hops = 0; e?.restoresEventId && byId.has(e.restoresEventId) && hops < byId.size; hops++) e = byId.get(e.restoresEventId);
    if (e?.actorId) takers.add(e.actorId);
  }
  return takers.size > 1;
}

/**
 * An invoice whose credit somebody took off by hand (a reopen that showed credit and no payment): what is left of it is his to settle,
 * or the same credit would come back by itself a moment later.
 */
export function creditUndoneByHand(events: LedgerEvent[]): boolean {
  const kindOf = new Map(events.map((e) => [e.id, e.kind]));
  return events.some((r) => {
    if (r.kind !== 'reopen') return false;
    const seen = (r.seenEventIds ?? []).flatMap((id) => kindOf.get(id) ?? []);
    return seen.includes('credit') && !seen.includes('payment');
  });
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
 * The latest reopen time of the ledger (ms), or null. Equal-ts reopens are interchangeable here.
 */
function latestReopenMs(events: LedgerEvent[]): number | null {
  let last: number | null = null;
  for (const e of events) if (e.kind === 'reopen' && (last === null || e.effectiveTs.getTime() > last)) last = e.effectiveTs.getTime();
  return last;
}

/**
 * Ruling R13: the payment events a reopen voided that nobody knowingly voided and nobody put
 * back. A pure function of the event SET (every arrival order gives the same list):
 * (reopen times are the derived ones, see withDerivedReopenTs)
 * - a `payment` event e (restore events included) is VOIDED iff e.effectiveTs < the latest reopen;
 * - SEEN iff some reopen R with e.effectiveTs < R.effectiveTs lists e.id in its seenEventIds
 *   (that device showed e as counted and voided it on purpose);
 * - RESTORED iff a restore event points at it (restoresEventId = e.id).
 * Returned: voided ∧ ¬seen ∧ ¬restored, sorted by id. Credits are never returned: a voided
 * credit is not lost money, it simply returns to the student's credit balance.
 */
export function unseenVoidedEvents(input: LedgerEvent[]): LedgerEvent[] {
  assertValidTimestamps(input);
  for (const r of input) if (r.kind === 'reopen' && !r.seenEventIds) throw new Error(`Ledger reopen event ${r.id} has no seenEventIds`);
  const events = withDerivedReopenTs(input);
  const last = latestReopenMs(events);
  if (last === null) return [];
  const reopens = events.filter((e) => e.kind === 'reopen');
  const restored = new Set(events.filter((e) => e.kind === 'payment' && e.restoresEventId).map((e) => e.restoresEventId as string));
  const seen = (e: LedgerEvent) => reopens.some((r) => e.effectiveTs.getTime() < r.effectiveTs.getTime() && r.seenEventIds!.includes(e.id));
  return events
    .filter((e) => e.kind === 'payment' && e.effectiveTs.getTime() < last && !seen(e) && !restored.has(e.id))
    .sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
}

/**
 * The invoice's voided_payment conflict (R13): the unseen voided payment events staff have not
 * acknowledged (`acknowledged` = event ids of acknowledged voided_payment conflicts), with
 * their total. Empty → no open conflict. A newly voided event later opens a conflict with
 * only that event.
 */
export function voidedPaymentConflict(events: LedgerEvent[], acknowledged: ReadonlySet<string>): { amount: bigint; eventIds: string[] } {
  const open = unseenVoidedEvents(events).filter((e) => !acknowledged.has(e.id));
  return { amount: sumMoney(open.map(amountOf)), eventIds: open.map((e) => e.id) };
}

/**
 * R13: a reopen's effective time is its (clamped) client time, raised to 1 ms after the newest
 * event it saw on this invoice, so a device whose clock is behind still voids what it saw.
 */
export function reopenEffectiveTs(clamped: Date, seen: readonly LedgerEvent[]): Date {
  let ms = msOf(clamped, 'reopen');
  for (const e of seen) ms = Math.max(ms, msOf(e.effectiveTs, `seen event ${e.id}`) + 1);
  return new Date(ms);
}

/**
 * R15: every reopen with its effective time DERIVED from the event set: the stored (clamped
 * client) time raised to 1 ms after the newest of its seen events present in the set
 * (reopenEffectiveTs). A seen event that reaches the server after its reopen therefore still
 * moves that reopen, so the result never depends on arrival order. Seen ids only ever name
 * payment/credit events (never reopens), so this needs no iteration. Other events unchanged.
 */
export function withDerivedReopenTs(events: LedgerEvent[]): LedgerEvent[] {
  const money = new Map(events.filter(isMoneyEvent).map((e) => [e.id, e]));
  return events.map((e) => {
    if (e.kind !== 'reopen' || !e.seenEventIds?.length) return e;
    const seen = e.seenEventIds.flatMap((id) => money.get(id) ?? []);
    const ts = reopenEffectiveTs(e.effectiveTs, seen);
    return ts.getTime() === e.effectiveTs.getTime() ? e : { ...e, effectiveTs: ts };
  });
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
