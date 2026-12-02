import { randomBytes } from 'node:crypto';
import { decryptCode } from '../access-codes/codes';
import {
  base32Decode,
  base32Encode,
  decryptTotpSecret,
  encryptTotpSecret,
  totpAt,
  TOTP_PERIOD_SECONDS,
  verifyTotp,
} from './totp';

// RFC 6238 Appendix B, SHA-1 seed (ASCII "12345678901234567890"); the 8-digit values truncated to 6.
const RFC_SECRET = Buffer.from('12345678901234567890', 'ascii');
const stepOf = (unixSeconds: number) => Math.floor(unixSeconds / TOTP_PERIOD_SECONDS);

describe('totpAt (RFC 6238, HMAC-SHA1, 6 digits)', () => {
  it.each([
    [59, '287082'],
    [1111111109, '081804'],
    [1234567890, '005924'],
    [2000000000, '279037'],
  ])('T=%i -> %s', (t, code) => {
    expect(totpAt(RFC_SECRET, stepOf(t))).toBe(code);
  });
});

describe('verifyTotp', () => {
  const secret = randomBytes(20);
  const nowMs = 1_800_000_015_000;
  const now = Math.floor(nowMs / 1000 / TOTP_PERIOD_SECONDS);

  it('accepts the current step and reports it', () => {
    expect(verifyTotp(secret, totpAt(secret, now), nowMs, 0)).toEqual({ ok: true, step: now });
  });

  it('accepts one step of drift either way', () => {
    expect(verifyTotp(secret, totpAt(secret, now - 1), nowMs, 0)).toEqual({ ok: true, step: now - 1 });
    expect(verifyTotp(secret, totpAt(secret, now + 1), nowMs, 0)).toEqual({ ok: true, step: now + 1 });
  });

  it('rejects two steps of drift either way', () => {
    expect(verifyTotp(secret, totpAt(secret, now - 2), nowMs, 0)).toEqual({ ok: false });
    expect(verifyTotp(secret, totpAt(secret, now + 2), nowMs, 0)).toEqual({ ok: false });
  });

  it('rejects the same step twice (replay) and any step at or before the last used one', () => {
    const code = totpAt(secret, now);
    const first = verifyTotp(secret, code, nowMs, 0);
    expect(first).toEqual({ ok: true, step: now });
    expect(verifyTotp(secret, code, nowMs, now)).toEqual({ ok: false });
    expect(verifyTotp(secret, totpAt(secret, now - 1), nowMs, now)).toEqual({ ok: false });
    expect(verifyTotp(secret, totpAt(secret, now + 1), nowMs, now)).toEqual({ ok: true, step: now + 1 });
  });

  it('rejects malformed codes', () => {
    for (const bad of ['', '12345', '1234567', 'abcdef', ' 123456', '12345a', '１２３４５６']) {
      expect(verifyTotp(secret, bad, nowMs, 0)).toEqual({ ok: false });
    }
  });

  it('rejects a code from another secret', () => {
    const other = randomBytes(20);
    let code = totpAt(other, now);
    // Astronomically unlikely, but keep the test deterministic.
    if ([now - 1, now, now + 1].some((s) => totpAt(secret, s) === code)) code = code === '000000' ? '000001' : '000000';
    expect(verifyTotp(secret, code, nowMs, 0)).toEqual({ ok: false });
  });
});

describe('base32 (RFC 4648, no padding)', () => {
  it('matches the RFC 4648 test vectors without padding', () => {
    const vectors: [string, string][] = [
      ['', ''],
      ['f', 'MY'],
      ['fo', 'MZXQ'],
      ['foo', 'MZXW6'],
      ['foob', 'MZXW6YQ'],
      ['fooba', 'MZXW6YTB'],
      ['foobar', 'MZXW6YTBOI'],
    ];
    for (const [plain, enc] of vectors) {
      expect(base32Encode(Buffer.from(plain))).toBe(enc);
      expect(base32Decode(enc).toString()).toBe(plain);
    }
  });

  it('round-trips random buffers', () => {
    for (let n = 0; n < 50; n++) {
      const b = randomBytes(n);
      expect(base32Decode(base32Encode(b)).equals(b)).toBe(true);
    }
  });

  it('rejects characters outside the alphabet', () => {
    expect(() => base32Decode('MZXW1')).toThrow();
    expect(() => base32Decode('MZ=W6')).toThrow();
  });
});

describe('TOTP secret at rest', () => {
  const key = randomBytes(32).toString('base64');

  it('encrypts as iv(12)|tag(16)|ciphertext and decrypts back', () => {
    const secret = randomBytes(20);
    const blob = encryptTotpSecret(secret, key);
    expect(blob.length).toBeGreaterThan(28);
    expect(blob.includes(secret)).toBe(false);
    expect(decryptTotpSecret(blob, key).equals(secret)).toBe(true);
  });

  it('uses a key derived from CODE_ENC_KEY, not CODE_ENC_KEY itself', () => {
    const secret = randomBytes(20);
    const blob = encryptTotpSecret(secret, key);
    // The access-code cipher (raw CODE_ENC_KEY) must not open it.
    expect(() => decryptCode(blob, key)).toThrow();
  });

  it('fails on a tampered blob', () => {
    const blob = encryptTotpSecret(randomBytes(20), key);
    blob[blob.length - 1] ^= 1;
    expect(() => decryptTotpSecret(blob, key)).toThrow();
  });
});
