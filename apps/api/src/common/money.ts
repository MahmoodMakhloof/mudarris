import { z } from 'zod';

/**
 * Money is a decimal string on the wire and `numeric(12,2)` in Postgres. All TypeScript
 * arithmetic happens here on bigint piastres; never Number()/parseFloat/+ on an amount.
 */
const UNSIGNED_RE = /^\d{1,10}(\.\d{1,2})?$/;
const SIGNED_RE = /^-?\d{1,10}(\.\d{1,2})?$/;

export const MONEY_FORMAT_MESSAGE = 'must be a decimal string like "250.00"';

/** Piastres in a string known to match SIGNED_RE. */
function toPiastres(s: string): bigint {
  const neg = s.startsWith('-');
  const [whole, frac = ''] = (neg ? s.slice(1) : s).split('.');
  const p = BigInt(whole) * 100n + BigInt(frac.padEnd(2, '0'));
  return neg ? -p : p;
}

/** Piastres of a validated or DB money string. Throws on a malformed value. */
export function parseMoney(s: string): bigint {
  if (typeof s !== 'string' || !SIGNED_RE.test(s)) throw new Error(`Malformed money value: ${String(s).slice(0, 40)}`);
  return toPiastres(s);
}

/** Always 2 decimals; `-` prefix for negatives. */
export function formatMoney(p: bigint): string {
  const neg = p < 0n;
  const abs = neg ? -p : p;
  const frac = (abs % 100n).toString().padStart(2, '0');
  return `${neg ? '-' : ''}${abs / 100n}.${frac}`;
}

/** Non-negative amount. */
export const zMoney = z.string().regex(UNSIGNED_RE, MONEY_FORMAT_MESSAGE);
/** Amount > 0. */
export const zPositiveMoney = zMoney.refine((s) => UNSIGNED_RE.test(s) && toPiastres(s) > 0n, 'must be greater than zero');
/** Signed delta, never zero. */
export const zSignedMoney = z
  .string()
  .regex(SIGNED_RE, MONEY_FORMAT_MESSAGE)
  .refine((s) => SIGNED_RE.test(s) && toPiastres(s) !== 0n, 'must not be zero');

/** M5: the largest amount one money command may carry (1,000,000.00 EGP), so sums never near numeric(12,2). */
export const MAX_COMMAND_AMOUNT = '1000000.00';
const MAX_COMMAND_PIASTRES = toPiastres(MAX_COMMAND_AMOUNT);
const CAP_MESSAGE = `must be at most ${MAX_COMMAND_AMOUNT}`;
/** A command amount: > 0 and ≤ MAX_COMMAND_AMOUNT. */
export const zCommandAmount = zPositiveMoney.refine((s) => UNSIGNED_RE.test(s) && toPiastres(s) <= MAX_COMMAND_PIASTRES, CAP_MESSAGE);
/** A command delta: non-zero and |delta| ≤ MAX_COMMAND_AMOUNT. */
export const zCommandDelta = zSignedMoney.refine((s) => {
  if (!SIGNED_RE.test(s)) return false;
  const p = toPiastres(s);
  return (p < 0n ? -p : p) <= MAX_COMMAND_PIASTRES;
}, CAP_MESSAGE);

const PERCENT_RE = /^\d{1,3}(\.\d{1,2})?$/;

/** Basis points (1/100 of a percent) of a percent given as number or decimal string. */
function toBasisPoints(percent: string | number): bigint {
  const s = typeof percent === 'number' ? percent.toFixed(2) : percent;
  if (!PERCENT_RE.test(s)) throw new Error(`Malformed percent: ${String(percent).slice(0, 20)}`);
  const [whole, frac = ''] = s.split('.');
  return BigInt(whole) * 100n + BigInt(frac.padEnd(2, '0'));
}

/**
 * `percent`% of `p`, half-up (away from zero for negatives). `'piastre'` rounds to 1
 * piastre; `'pound'` rounds the piastre result to a whole pound (multiple of 100), half-up.
 */
export function percentOf(p: bigint, percent: string | number, round: 'piastre' | 'pound'): bigint {
  const bp = toBasisPoints(percent);
  const halfUp = (n: bigint, d: bigint): bigint => (n < 0n ? -((-n * 2n + d) / (2n * d)) : (n * 2n + d) / (2n * d));
  const piastres = halfUp(p * bp, 10000n);
  return round === 'piastre' ? piastres : halfUp(piastres, 100n) * 100n;
}

export const minMoney = (a: bigint, b: bigint): bigint => (a < b ? a : b);
export const maxMoney = (a: bigint, b: bigint): bigint => (a > b ? a : b);
export const sumMoney = (xs: readonly bigint[]): bigint => xs.reduce((a, b) => a + b, 0n);
