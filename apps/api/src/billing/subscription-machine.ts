import type { PayMethod } from './payment-gateway';
import type { BillingInterval, PlanCode } from './plans';

/**
 * Pure subscription state machine: no I/O. All day arithmetic uses Africa/Cairo calendar days
 * (Egypt observes DST, so 24h multiples are wrong twice a year).
 */
export type SubStatus = 'trial' | 'active' | 'past_due' | 'suspended' | 'cancelled';

export interface SubState {
  status: SubStatus;
  planCode: PlanCode;
  interval: BillingInterval;
  trialEndsAt: Date | null;
  currentPeriodEnd: Date | null;
  pastDueSince: Date | null;
  autoRenew: boolean;
  cancelAtPeriodEnd: boolean;
  creditMonths: number;
  paymentMethod: PayMethod | null;
}

/** Reminder this many Cairo days before expiry. */
export const RENEWAL_REMINDER_DAYS = 3;
/** past_due keeps full functionality for this many days. */
export const GRACE_DAYS = 5;
/** Retry on these days after pastDueSince (day 0 is the failed charge itself). */
export const RETRY_DAYS: readonly number[] = [3, 5];
/** Suspended from this day after pastDueSince. */
export const SUSPEND_DAY = 6;

export type DunningAction = 'none' | 'reminder' | 'charge' | 'retry' | 'final_retry' | 'suspend' | 'expire_trial' | 'cancel';

const TZ = 'Africa/Cairo';
const DAY_MS = 86_400_000;
const fmt = new Intl.DateTimeFormat('en-GB', {
  timeZone: TZ, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit',
  hour: '2-digit', minute: '2-digit', second: '2-digit',
});

interface Wall { y: number; m: number; d: number; h: number; mi: number; s: number }

function cairoWall(t: Date): Wall {
  const p: Record<string, number> = {};
  for (const x of fmt.formatToParts(t)) if (x.type !== 'literal') p[x.type] = Number(x.value);
  return { y: p.year, m: p.month, d: p.day, h: p.hour, mi: p.minute, s: p.second };
}

const pad = (n: number, w = 2) => String(n).padStart(w, '0');

/** 'YYYY-MM-DD' of the instant in Africa/Cairo. */
export const cairoDay = (d: Date): string => {
  const w = cairoWall(d);
  return `${pad(w.y, 4)}-${pad(w.m)}-${pad(w.d)}`;
};

const dayNumber = (day: string): number => Date.UTC(+day.slice(0, 4), +day.slice(5, 7) - 1, +day.slice(8, 10)) / DAY_MS;

/** Whole Cairo calendar days from `from`'s day to `to`'s day (negative when `to` is earlier). */
export const cairoDaysBetween = (from: Date, to: Date): number => dayNumber(cairoDay(to)) - dayNumber(cairoDay(from));

/** Whole days after today before `end`: 0 on the last one. An end at midnight belongs to the day it closes, not to the next. */
export const daysLeftUntil = (now: Date, end: Date): number => Math.max(0, cairoDaysBetween(now, new Date(end.getTime() - 1)));

/** The instant at which the Cairo wall clock reads `w` (Date.UTC normalises overflowing fields). */
function fromCairoWall(w: Wall): Date {
  const naive = Date.UTC(w.y, w.m - 1, w.d, w.h, w.mi, w.s);
  for (const off of [2, 3]) {
    const cand = new Date(naive - off * 3_600_000);
    const c = cairoWall(cand);
    if (Date.UTC(c.y, c.m - 1, c.d, c.h, c.mi, c.s) === naive) return cand;
  }
  // The wall time does not exist (spring-forward gap, Egypt skips 00:00-01:00): use the winter offset,
  // which lands just after the gap.
  return new Date(naive - 2 * 3_600_000);
}

/** `months` calendar months later at the same Cairo time of day; the day is clamped to the month end. */
export function addMonthsCairo(d: Date, months: number): Date {
  const w = cairoWall(d);
  const total = w.y * 12 + (w.m - 1) + months;
  const y = Math.floor(total / 12);
  const m = ((total % 12) + 12) % 12;
  const last = new Date(Date.UTC(y, m + 1, 0)).getUTCDate();
  return fromCairoWall({ ...w, y, m: m + 1, d: Math.min(w.d, last) });
}

/** `days` Cairo calendar days later at the same Cairo time of day (DST-safe). */
export function addDaysCairo(d: Date, days: number): Date {
  const w = cairoWall(d);
  return fromCairoWall({ ...w, d: w.d + days });
}

/** The end of the Cairo calendar day that is `days` after `d`'s day (Cairo midnight starting the next day). */
export function endOfCairoDayPlus(d: Date, days: number): Date {
  const w = cairoWall(d);
  return fromCairoWall({ y: w.y, m: w.m, d: w.d + days + 1, h: 0, mi: 0, s: 0 });
}

/**
 * RULE (pinned): the trial ends at the END of Cairo calendar day cairoDay(createdAt) + trialDays,
 * i.e. at Cairo midnight starting day +trialDays+1. The creation day is not counted as one of the
 * days. 30 days created 2026-12-04T23:30Z (Cairo day 2026-12-05) -> ends the end of 2027-01-04 Cairo.
 * `trialDays` comes from billing_settings at sign-up; a running trial keeps the end it was given.
 */
export function trialEndsAtFor(createdAt: Date, trialDays: number): Date {
  const start = dayNumber(cairoDay(createdAt));
  const endDay = new Date((start + trialDays + 1) * DAY_MS);
  return fromCairoWall({ y: endDay.getUTCFullYear(), m: endDay.getUTCMonth() + 1, d: endDay.getUTCDate(), h: 0, mi: 0, s: 0 });
}

/**
 * What the dunning job should do for this subscription now. Idempotent per Cairo day: reminder, retry
 * and final_retry fire only on their exact day; the job dedupes within the day.
 * An expired active subscription returns 'charge' regardless of auto-renew or card: the job decides
 * (no card token or autoRenew=false -> markRenewalFailed, which starts the grace period).
 */
export function dueAction(s: SubState, now: Date): DunningAction {
  switch (s.status) {
    case 'trial':
      return s.trialEndsAt && now.getTime() >= s.trialEndsAt.getTime() ? 'expire_trial' : 'none';
    case 'active': {
      const end = s.currentPeriodEnd;
      if (!end) return 'none';
      if (s.cancelAtPeriodEnd) return now.getTime() >= end.getTime() ? 'cancel' : 'none';
      const left = cairoDaysBetween(now, end);
      if (left <= 0) return 'charge';
      return left === RENEWAL_REMINDER_DAYS ? 'reminder' : 'none';
    }
    case 'past_due': {
      if (!s.pastDueSince) return 'none';
      const n = cairoDaysBetween(s.pastDueSince, now);
      if (n >= SUSPEND_DAY) return 'suspend';
      if (n === RETRY_DAYS[1]) return 'final_retry';
      if (n === RETRY_DAYS[0]) return 'retry';
      return 'none';
    }
    default:
      return 'none';
  }
}

/**
 * A successful payment. While `active` with paid time left, the new months are added after currentPeriodEnd
 * (no forfeited days: early renewal, upgrade, or a dunning link paid after the charge). From trial, past_due,
 * suspended or an expired period (spec 5.1) the new period starts at paidAt.
 */
export function onPaymentSuccess(
  s: SubState,
  p: { planCode: PlanCode; interval: BillingInterval; paidAt: Date; paymentMethod?: PayMethod | null },
): SubState {
  const months = (p.interval === 'year' ? 12 : 1) + s.creditMonths;
  const base = s.status === 'active' && s.currentPeriodEnd && s.currentPeriodEnd.getTime() > p.paidAt.getTime() ? s.currentPeriodEnd : p.paidAt;
  return {
    ...s,
    status: 'active',
    planCode: p.planCode,
    interval: p.interval,
    currentPeriodEnd: addMonthsCairo(base, months),
    pastDueSince: null,
    cancelAtPeriodEnd: false,
    creditMonths: 0,
    paymentMethod: p.paymentMethod ?? s.paymentMethod,
  };
}

/** A failed renewal: active -> past_due; repeated failures keep the first pastDueSince. */
export function onRenewalFailure(s: SubState, now: Date): SubState {
  if (s.status !== 'active' && s.status !== 'past_due') return s;
  return { ...s, status: 'past_due', pastDueSince: s.pastDueSince ?? now };
}
