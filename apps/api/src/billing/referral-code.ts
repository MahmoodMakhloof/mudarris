import { randomInt } from 'node:crypto';

/** Crockford base32: no I, L, O, U (they read as 1, 1, 0 and invite accidental words). */
const ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

const chars = (n: number): string => Array.from({ length: n }, () => ALPHABET[randomInt(ALPHABET.length)]).join('');

/** Teacher referral code, e.g. `T-8KQ3`. Callers retry on a unique violation. */
export const newReferralCode = (): string => `T-${chars(4)}`;

/** Public, non-secret family invite code, e.g. `fam_8KQ3ZX`. */
export const newFamilyCode = (): string => `fam_${chars(6)}`;
