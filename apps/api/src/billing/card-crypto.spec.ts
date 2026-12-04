import { randomBytes } from 'node:crypto';
import { decryptToken, encryptToken } from './card-crypto';

const key = randomBytes(32);

describe('card-crypto', () => {
  it('round-trips', () => {
    expect(decryptToken(encryptToken('tok_123456', key), key)).toBe('tok_123456');
  });
  it('uses a random IV per call and never embeds the plaintext', () => {
    const a = encryptToken('tok_123456', key);
    expect(a).not.toBe(encryptToken('tok_123456', key));
    expect(a).not.toContain('tok_123456');
    expect(Buffer.from(a, 'base64').toString('latin1')).not.toContain('tok_123456');
  });
  it('rejects a flipped byte and a wrong key', () => {
    const buf = Buffer.from(encryptToken('tok_123456', key), 'base64');
    buf[buf.length - 1] ^= 1;
    expect(() => decryptToken(buf.toString('base64'), key)).toThrow();
    expect(() => decryptToken(encryptToken('x', key), randomBytes(32))).toThrow();
    expect(() => decryptToken('AAAA', key)).toThrow();
  });
});
