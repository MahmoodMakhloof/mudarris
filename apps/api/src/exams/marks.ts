import { z } from 'zod';

/**
 * Marks are a decimal string on the wire (≤ 9999.99) and `numeric(7,2)` in Postgres. All
 * TypeScript arithmetic on marks happens here on bigint hundredths; never Number()/parseFloat/+.
 */
const MARKS_RE = /^\d{1,4}(\.\d{1,2})?$/;

export const MARKS_FORMAT_MESSAGE = 'must be a decimal string like "5.00" (at most 9999.99)';

/** Hundredths of a string known to match MARKS_RE. */
function toHundredths(s: string): bigint {
  const [whole, frac = ''] = s.split('.');
  return BigInt(whole) * 100n + BigInt(frac.padEnd(2, '0'));
}

/** Non-negative marks. */
export const zMarks: z.ZodType<string> = z.string().regex(MARKS_RE, MARKS_FORMAT_MESSAGE);
/** Marks > 0. */
export const zPositiveMarks: z.ZodType<string> = z
  .string()
  .regex(MARKS_RE, MARKS_FORMAT_MESSAGE)
  .refine((s) => MARKS_RE.test(s) && toHundredths(s) > 0n, 'must be greater than zero');

/** Hundredths of a validated or DB marks string. Throws on a malformed value. */
export function parseMarks(s: string): bigint {
  if (typeof s !== 'string' || !MARKS_RE.test(s)) throw new Error(`Malformed marks value: ${String(s).slice(0, 40)}`);
  return toHundredths(s);
}

/** Always 2 decimals; `-` prefix for negatives. */
export function formatMarks(h: bigint): string {
  const neg = h < 0n;
  const abs = neg ? -h : h;
  return `${neg ? '-' : ''}${abs / 100n}.${(abs % 100n).toString().padStart(2, '0')}`;
}

/** `eff / total` as a percentage string with 2 decimals, half-up; `total = 0` → `"0.00"`. */
export function percentOf(eff: bigint, total: bigint): string {
  if (total <= 0n || eff <= 0n) return '0.00';
  return formatMarks((eff * 10000n * 2n + total) / (2n * total));
}

/** Mean of hundredths values, half-up to 0.01 (non-negative inputs); `null` when there are none. */
export function averageOf(hs: readonly bigint[]): string | null {
  if (hs.length === 0) return null;
  const n = BigInt(hs.length);
  const sum = hs.reduce((a, b) => a + b, 0n);
  return formatMarks((sum * 2n + n) / (2n * n));
}
