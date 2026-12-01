import { signLanProof } from './lan-proof';

describe('signLanProof', () => {
  // Fixed vector shared with the Phase 3 Dart port. Computed once with:
  //   printf 'mudarris-exam|v1|n-123' | openssl dgst -sha256 -mac HMAC \
  //     -macopt hexkey:000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f
  const SECRET = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8'; // base64url of bytes 0..31

  it('matches the openssl vector (key = the 32 decoded bytes)', () => {
    expect(signLanProof(SECRET, 1, 'n-123')).toBe('4b6d19136e131003c9548a6864acdf20594e4f60d2e541e8cc2960adecc4986e');
  });

  it('depends on version and nonce', () => {
    const base = signLanProof(SECRET, 1, 'n-123');
    expect(signLanProof(SECRET, 2, 'n-123')).not.toBe(base);
    expect(signLanProof(SECRET, 1, 'n-124')).not.toBe(base);
    expect(base).toMatch(/^[0-9a-f]{64}$/);
  });
});
