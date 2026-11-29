import { createHmac, timingSafeEqual } from 'node:crypto';

export const FORM_MIN_FILL_MS = 4_000;
export const FORM_MAX_AGE_MS = 2 * 3600_000;

export type FormTokenStatus = 'ok' | 'too_fast' | 'expired' | 'invalid';

const b64 = (s: string | Buffer) => Buffer.from(s).toString('base64url');
const mac = (secret: string, payload: string) => createHmac('sha256', secret).update(payload).digest();

/** `base64url(issuedAtMs.tenantId).base64url(HMAC-SHA256(secret, payload))`. */
export function signFormToken(secret: string, tenantId: string, nowMs: number): string {
  const payload = `${nowMs}.${tenantId}`;
  return `${b64(payload)}.${b64(mac(secret, payload))}`;
}

/** Checks signature and tenant binding first (`invalid`), then fill time (min 4 s, max 2 h). */
export function verifyFormToken(secret: string, token: string, tenantId: string, nowMs: number): FormTokenStatus {
  const parts = token.split('.');
  if (parts.length !== 2 || !parts[0] || !parts[1]) return 'invalid';
  const payload = Buffer.from(parts[0], 'base64url').toString('utf8');
  const given = Buffer.from(parts[1], 'base64url');
  const expected = mac(secret, payload);
  if (given.length !== expected.length || !timingSafeEqual(given, expected)) return 'invalid';
  const m = /^(\d{1,15})\.(.+)$/.exec(payload);
  if (!m || m[2] !== tenantId) return 'invalid';
  const age = nowMs - Number(m[1]);
  if (age < FORM_MIN_FILL_MS) return 'too_fast';
  if (age > FORM_MAX_AGE_MS) return 'expired';
  return 'ok';
}
