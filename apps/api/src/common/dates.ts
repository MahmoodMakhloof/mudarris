import { sql, type RawBuilder } from 'kysely';
import { z } from 'zod';

/** Years the API accepts in any date or timestamp (Postgres rejects year 0; nothing real is outside this). */
export const MIN_YEAR = 1900;
export const MAX_YEAR = 2999;

/** True for a real calendar date written YYYY-MM-DD with a year in [MIN_YEAR, MAX_YEAR]. Never throws. */
export function isValidIsoDate(s: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(s)) return false;
  const year = Number(s.slice(0, 4));
  if (year < MIN_YEAR || year > MAX_YEAR) return false;
  const t = Date.parse(`${s}T00:00:00Z`);
  return !Number.isNaN(t) && new Date(t).toISOString().startsWith(s);
}

const isoTimestamp = z.iso.datetime({ offset: true });

/**
 * True for an ISO-8601 timestamp with seconds and a Z or numeric offset (zod
 * `iso.datetime({offset:true})`) whose date part is a real calendar date with a year
 * in [MIN_YEAR, MAX_YEAR] as written. Never throws.
 */
export function isValidIsoTimestamp(s: unknown): s is string {
  return typeof s === 'string' && s.length <= 40 && isoTimestamp.safeParse(s).success && isValidIsoDate(s.slice(0, 10));
}

const MONTH_RE = /^\d{4}-(0[1-9]|1[0-2])$/;

/** True for a month key YYYY-MM with a year in [MIN_YEAR, MAX_YEAR]. Never throws. */
export function isValidMonth(s: string): boolean {
  if (typeof s !== 'string' || !MONTH_RE.test(s)) return false;
  const year = Number(s.slice(0, 4));
  return year >= MIN_YEAR && year <= MAX_YEAR;
}

export const zMonth = z.string().refine(isValidMonth, 'must be a month like "2026-11"');

/** The month key of a YYYY-MM-DD date. */
export const monthOf = (date: string): string => date.slice(0, 7);

/** The month `n` months after `month` (n may be negative). */
export function addMonths(month: string, n: number): string {
  const total = Number(month.slice(0, 4)) * 12 + (Number(month.slice(5, 7)) - 1) + n;
  const y = Math.floor(total / 12);
  return `${String(y).padStart(4, '0')}-${String((total % 12 + 12) % 12 + 1).padStart(2, '0')}`;
}

/** Last day of a month as YYYY-MM-DD. */
export function lastDayOfMonth(month: string): string {
  const day = new Date(Date.UTC(Number(month.slice(0, 4)), Number(month.slice(5, 7)), 0)).getUTCDate();
  return `${month}-${String(day).padStart(2, '0')}`;
}

/** The date `n` days after `date` (n may be negative). */
export function addDays(date: string, n: number): string {
  return new Date(Date.parse(`${date}T00:00:00Z`) + n * 86_400_000).toISOString().slice(0, 10);
}

/** SQL fragment: the tenant-local calendar date at `now` (default: the database clock). */
export function tenantTodaySql(tz: string, now?: string | Date | null): RawBuilder<string> {
  return sql<string>`((coalesce(${now ?? null}::timestamptz, now())) at time zone ${tz})::date`;
}
