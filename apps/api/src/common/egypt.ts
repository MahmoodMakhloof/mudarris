/** Egyptian education constants and phone canonicalisation (shared with the migrations' CHECK lists). */
export const STAGES = ['primary', 'preparatory', 'secondary'] as const;
export type Stage = (typeof STAGES)[number];

export const GRADES = [
  '1st_primary', '2nd_primary', '3rd_primary', '4th_primary', '5th_primary', '6th_primary',
  '1st_preparatory', '2nd_preparatory', '3rd_preparatory',
  '1st_secondary', '2nd_secondary', '3rd_secondary',
] as const;
export type Grade = (typeof GRADES)[number];

export const TERMS = ['term1', 'term2'] as const;
export type Term = (typeof TERMS)[number];

const ARABIC_INDIC_ZERO = 0x0660;
const PERSIAN_ZERO = 0x06f0;

/**
 * Canonical Egyptian mobile `^01[0125][0-9]{8}$`, or null. Accepts spaces/dashes/dots/parentheses,
 * Arabic-Indic and Persian digits, and the +20 / 0020 / 20 country prefixes.
 */
export function canonicalEgyptPhone(input: string): string | null {
  let s = input
    .replace(/[٠-٩]/g, (c) => String(c.charCodeAt(0) - ARABIC_INDIC_ZERO))
    .replace(/[۰-۹]/g, (c) => String(c.charCodeAt(0) - PERSIAN_ZERO))
    .replace(/[\s\-.()]/g, '');
  if (s.startsWith('+20')) s = `0${s.slice(3)}`;
  else if (s.startsWith('0020')) s = `0${s.slice(4)}`;
  else if (s.startsWith('20') && s.length === 12) s = `0${s.slice(2)}`;
  return /^01[0125][0-9]{8}$/.test(s) ? s : null;
}
