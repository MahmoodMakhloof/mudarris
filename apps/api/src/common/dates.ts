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
