import { createHmac } from 'node:crypto';

/** A rotated-out LAN secret version stays valid this long after its rotation. */
export const LAN_SECRET_GRACE_MS = 86_400_000;

/**
 * Reference implementation of the LAN exam proof: hex(HMAC-SHA256(secret, "mudarris-exam|v<version>|<nonce>")),
 * keyed with the 32 bytes the base64url secret decodes to. The API never verifies proofs (the teacher's LAN
 * server does); this exists for the shared test vector (Phase 3 Dart ports it).
 */
export function signLanProof(secretB64url: string, version: number, nonce: string): string {
  return createHmac('sha256', Buffer.from(secretB64url, 'base64url')).update(`mudarris-exam|v${version}|${nonce}`, 'utf8').digest('hex');
}
