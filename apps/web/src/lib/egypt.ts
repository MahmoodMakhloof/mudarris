// Port of apps/api/src/common/egypt.ts canonicalEgyptPhone (keep in step; test/egypt.test.ts shares the API vectors).

const ARABIC_INDIC_ZERO = 0x0660;
const PERSIAN_ZERO = 0x06f0;

/** Arabic-Indic and Persian digits, as an Arabic keyboard types them, to 0-9. */
export const westernDigits = (s: string): string =>
  s
    .replace(/[٠-٩]/g, (c) => String(c.charCodeAt(0) - ARABIC_INDIC_ZERO))
    .replace(/[۰-۹]/g, (c) => String(c.charCodeAt(0) - PERSIAN_ZERO));

/**
 * Canonical Egyptian mobile `^01[0125][0-9]{8}$`, or null. Accepts spaces/dashes/dots/parentheses,
 * Arabic-Indic and Persian digits, and the +20 / 0020 / 20 country prefixes.
 */
export function canonicalEgyptPhone(input: string): string | null {
  let s = westernDigits(input).replace(/[\s\-.()]/g, '');
  if (s.startsWith('+20')) s = `0${s.slice(3)}`;
  else if (s.startsWith('0020')) s = `0${s.slice(4)}`;
  else if (s.startsWith('20') && s.length === 12) s = `0${s.slice(2)}`;
  return /^01[0125][0-9]{8}$/.test(s) ? s : null;
}
