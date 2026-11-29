import { randomBytes } from 'node:crypto';
import { decryptCode, encryptCode, formatCode, generateCode, hmacCode, normalizeCode } from './codes';

describe('access code helpers', () => {
  const key = randomBytes(32).toString('base64');
  it('generates 12 Crockford chars that normalise to themselves', () => {
    for (let i = 0; i < 50; i++) {
      const c = generateCode();
      expect(c).toMatch(/^[0-9A-HJKMNP-TV-Z]{12}$/);
      expect(normalizeCode(c)).toBe(c);
    }
  });
  it('formats and normalises confusable input', () => {
    expect(formatCode('ABCD1234EFGH')).toBe('ABCD-1234-EFGH');
    expect(normalizeCode(' abcd-1234-efgh ')).toBe('ABCD1234EFGH');
    expect(normalizeCode('ABCD-I234-EFGH')).toBe('ABCD1234EFGH');
    expect(normalizeCode('ABCD-l234-EFGH')).toBe('ABCD1234EFGH');
    expect(normalizeCode('OBCD-1234-EFGH')).toBe('0BCD1234EFGH');
    expect(normalizeCode('ABCD-1234-EFG')).toBeNull();
    expect(normalizeCode('ABCD-1234-EFGU')).toBeNull();
  });
  it('hmac is deterministic and pepper-dependent', () => {
    expect(hmacCode('ABCD1234EFGH', 'p'.repeat(16)).equals(hmacCode('ABCD1234EFGH', 'p'.repeat(16)))).toBe(true);
    expect(hmacCode('ABCD1234EFGH', 'p'.repeat(16)).equals(hmacCode('ABCD1234EFGH', 'q'.repeat(16)))).toBe(false);
  });
  it('encrypts round-trip with a fresh IV and rejects tampering', () => {
    const a = encryptCode('ABCD1234EFGH', key);
    const b = encryptCode('ABCD1234EFGH', key);
    expect(a.equals(b)).toBe(false);
    expect(decryptCode(a, key)).toBe('ABCD1234EFGH');
    a[a.length - 1] ^= 1;
    expect(() => decryptCode(a, key)).toThrow();
  });
});
