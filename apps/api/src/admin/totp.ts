import { createHmac, hkdfSync, timingSafeEqual } from 'node:crypto';
import { decryptCode, encryptCode } from '../access-codes/codes';

/** RFC 6238 parameters of the admin second factor (the defaults every authenticator app uses). */
export const TOTP_PERIOD_SECONDS = 30;
export const TOTP_DIGITS = 6;
/** Steps of clock drift accepted either side of now (now-1, now, now+1). */
export const TOTP_DRIFT_STEPS = 1;
/** 160-bit secret, the RFC 4226 recommendation for HMAC-SHA1. */
export const TOTP_SECRET_BYTES = 20;

const CODE_RE = /^[0-9]{6}$/;

/** HOTP(secret, step) per RFC 4226 / RFC 6238: HMAC-SHA1, dynamic truncation, 6 digits. */
export function totpAt(secret: Buffer, step: number): string {
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(step));
  const mac = createHmac('sha1', secret).update(counter).digest();
  const offset = mac[mac.length - 1] & 0x0f;
  const bin = mac.readUInt32BE(offset) & 0x7fffffff;
  return String(bin % 10 ** TOTP_DIGITS).padStart(TOTP_DIGITS, '0');
}

/**
 * Checks `code` against the steps now-1, now and now+1 (30 s period). Accepts only a step greater than
 * `lastStep` (the last step that logged in), so a code can never be used twice, nor can an older one.
 * Every candidate is compared in constant time and none short-circuits.
 */
export function verifyTotp(
  secret: Buffer,
  code: string,
  nowMs: number,
  lastStep: number,
): { ok: true; step: number } | { ok: false } {
  if (typeof code !== 'string' || !CODE_RE.test(code)) return { ok: false };
  const now = Math.floor(nowMs / 1000 / TOTP_PERIOD_SECONDS);
  const given = Buffer.from(code, 'ascii');
  let matched = -1;
  for (let s = now - TOTP_DRIFT_STEPS; s <= now + TOTP_DRIFT_STEPS; s++) {
    const hit = timingSafeEqual(Buffer.from(totpAt(secret, s), 'ascii'), given);
    // Prefer the newest matching step that is still unused (a 6-digit collision is possible, if rare).
    if (hit && s > lastStep) matched = s;
  }
  return matched >= 0 ? { ok: true, step: matched } : { ok: false };
}

const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

/** RFC 4648 base32, upper case, no padding (the otpauth `secret=` format). */
export function base32Encode(buf: Buffer): string {
  let out = '';
  let bits = 0;
  let value = 0;
  for (const byte of buf) {
    value = (value << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      out += ALPHABET[(value >>> (bits - 5)) & 31];
      bits -= 5;
    }
    value &= (1 << bits) - 1;
  }
  if (bits > 0) out += ALPHABET[(value << (5 - bits)) & 31];
  return out;
}

/** Inverse of base32Encode. Case-insensitive; throws on any character outside the alphabet (padding included). */
export function base32Decode(s: string): Buffer {
  const out: number[] = [];
  let bits = 0;
  let value = 0;
  for (const ch of s.toUpperCase()) {
    const i = ALPHABET.indexOf(ch);
    if (i < 0) throw new Error('invalid base32');
    value = (value << 5) | i;
    bits += 5;
    if (bits >= 8) {
      out.push((value >>> (bits - 8)) & 0xff);
      bits -= 8;
    }
    value &= (1 << bits) - 1;
  }
  return Buffer.from(out);
}

/** HKDF-SHA256(CODE_ENC_KEY, salt '', info 'mudarris-admin-totp', 32): a key used for nothing else. */
function totpKeyB64(codeEncKeyB64: string): string {
  const ikm = Buffer.from(codeEncKeyB64, 'base64');
  return Buffer.from(hkdfSync('sha256', ikm, Buffer.alloc(0), 'mudarris-admin-totp', 32)).toString('base64');
}

/** AES-256-GCM, stored as iv(12)|tag(16)|ciphertext (the access-code cipher, under the derived key). */
export function encryptTotpSecret(secret: Buffer, codeEncKeyB64: string): Buffer {
  return encryptCode(base32Encode(secret), totpKeyB64(codeEncKeyB64));
}

export function decryptTotpSecret(blob: Buffer, codeEncKeyB64: string): Buffer {
  return base32Decode(decryptCode(blob, totpKeyB64(codeEncKeyB64)));
}

/** The provisioning URI an authenticator app scans (printed once by create-admin). */
export function otpauthUri(email: string, secret: Buffer): string {
  const label = encodeURIComponent(email).replace(/%40/g, '@');
  return (
    `otpauth://totp/Mudarris:${label}?secret=${base32Encode(secret)}` +
    `&issuer=Mudarris&algorithm=SHA1&digits=${TOTP_DIGITS}&period=${TOTP_PERIOD_SECONDS}`
  );
}
