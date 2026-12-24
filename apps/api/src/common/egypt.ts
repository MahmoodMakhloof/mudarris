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

/**
 * Where InstaPay sends money, in the form the apps show and copy, or null: a payment address (`ahmed@instapay`; the bare name is
 * completed), an Egyptian mobile, or the link the app itself gives out (`https://ipn.eg/...`).
 */
export function canonicalInstapay(input: string): string | null {
  const s = input.trim();
  if (/^https:\/\/ipn\.eg\/[A-Za-z0-9/._~-]{3,80}$/.test(s)) return s;
  const phone = canonicalEgyptPhone(s);
  if (phone) return phone;
  const address = s.toLowerCase().replace(/@instapay$/, '');
  return /^(?=.*[a-z])[a-z0-9][a-z0-9._-]{1,38}[a-z0-9]$/.test(address) ? `${address}@instapay` : null;
}
