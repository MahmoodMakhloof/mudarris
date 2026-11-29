import { createCipheriv, createDecipheriv, createHmac, randomBytes } from 'node:crypto';

const ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ'; // Crockford base32 (no I L O U)
const CODE_LEN = 12;
const CARD_LEN = 8;

function randomChars(n: number): string {
  // 256 is a multiple of 32, so `& 31` is unbiased.
  return Array.from(randomBytes(n), (b) => ALPHABET[b & 31]).join('');
}

/** 12 random Crockford chars (60 bits), no separators. */
export const generateCode = (): string => randomChars(CODE_LEN);
/** 8 random Crockford chars printed on the student's card; unique per tenant. */
export const generateCardCode = (): string => randomChars(CARD_LEN);

/** Uppercase, strip '-' and whitespace, I/L -> 1, O -> 0; null if not a valid 12-char code. */
export function normalizeCode(input: string): string | null {
  if (typeof input !== 'string') return null;
  const c = input.toUpperCase().replace(/[-\s]/g, '').replace(/[IL]/g, '1').replace(/O/g, '0');
  return c.length === CODE_LEN && [...c].every((ch) => ALPHABET.includes(ch)) ? c : null;
}

/** XXXX-XXXX-XXXX */
export const formatCode = (code: string): string => `${code.slice(0, 4)}-${code.slice(4, 8)}-${code.slice(8, 12)}`;

export const hmacCode = (code: string, pepper: string): Buffer => createHmac('sha256', pepper).update(code).digest();

/** iv(12) || tag(16) || ciphertext, fresh random IV every time. */
export function encryptCode(code: string, keyB64: string): Buffer {
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', Buffer.from(keyB64, 'base64'), iv);
  const ct = Buffer.concat([cipher.update(code, 'utf8'), cipher.final()]);
  return Buffer.concat([iv, cipher.getAuthTag(), ct]);
}

export function decryptCode(blob: Buffer, keyB64: string): string {
  const d = createDecipheriv('aes-256-gcm', Buffer.from(keyB64, 'base64'), blob.subarray(0, 12));
  d.setAuthTag(blob.subarray(12, 28));
  return Buffer.concat([d.update(blob.subarray(28)), d.final()]).toString('utf8');
}
