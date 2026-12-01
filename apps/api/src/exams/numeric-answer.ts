/**
 * Numeric answers compare as exact reduced rationals (bigint), never floats. Students may type
 * Arabic-Indic/Persian digits, `٫` or `,` as the decimal separator and `−` as the minus sign.
 */
const DECIMAL_RE = /^-?\d+(\.\d+)?$/;
const FRACTION_RE = /^-?\d+\/\d+$/;

function toAsciiDigits(s: string): string {
  return s.replace(/[٠-٩۰-۹]/g, (c) => {
    const code = c.charCodeAt(0);
    return String(code >= 0x06f0 ? code - 0x06f0 : code - 0x0660);
  });
}

function gcd(a: bigint, b: bigint): bigint {
  let x = a < 0n ? -a : a;
  let y = b;
  while (y !== 0n) [x, y] = [y, x % y];
  return x;
}

function reduce(num: bigint, den: bigint): { num: bigint; den: bigint } {
  const g = gcd(num, den); // den > 0, so g > 0
  return { num: num / g, den: den / g };
}

/** The reduced rational a student string denotes, or null when it is not a plain number/fraction. */
export function normalizeNumeric(s: string): { num: bigint; den: bigint } | null {
  if (typeof s !== 'string') return null;
  const t = toAsciiDigits(s.trim()).replace(/[٫,]/g, '.').replace(/−/g, '-');
  if (DECIMAL_RE.test(t)) {
    const neg = t.startsWith('-');
    const [whole, frac = ''] = (neg ? t.slice(1) : t).split('.');
    const den = 10n ** BigInt(frac.length);
    const num = BigInt(whole) * den + (frac ? BigInt(frac) : 0n);
    return reduce(neg ? -num : num, den);
  }
  if (FRACTION_RE.test(t)) {
    const [n, d] = t.split('/');
    const den = BigInt(d);
    if (den === 0n) return null;
    return reduce(BigInt(n), den);
  }
  return null;
}

/** True when `given` equals any accepted answer exactly. */
export function numericEquals(given: string, accepted: string[]): boolean {
  const g = normalizeNumeric(given);
  if (!g) return false;
  return accepted.some((a) => {
    const x = normalizeNumeric(a);
    return x !== null && x.num === g.num && x.den === g.den;
  });
}
