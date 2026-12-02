import { signLanProof, signLanTicket } from './lan-proof';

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

describe('signLanTicket', () => {
  // Same vector as packages/mudarris_api/test/ids/lan_proof_test.dart. Computed once with:
  //   printf 'mudarris-exam-login|v1|35fb7514-0876-43c2-b873-091ac91b1a3a' | openssl dgst -sha256 -mac HMAC \
  //     -macopt hexkey:000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f
  const SECRET = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8'; // base64url of bytes 0..31
  const STUDENT = '35fb7514-0876-43c2-b873-091ac91b1a3a';

  it('matches the openssl vector (key = the 32 decoded bytes)', () => {
    expect(signLanTicket(SECRET, 1, STUDENT)).toBe('4ed4fc2a5fe52b58230ae1fd196392ba390d72b04a4d75c30e9d9a0bc2cceecd');
  });

  it('lowercases the student id and differs per version and student', () => {
    const base = signLanTicket(SECRET, 1, STUDENT);
    expect(signLanTicket(SECRET, 1, STUDENT.toUpperCase())).toBe(base);
    expect(signLanTicket(SECRET, 2, STUDENT)).not.toBe(base);
    expect(signLanTicket(SECRET, 1, '35fb7514-0876-43c2-b873-091ac91b1a3b')).not.toBe(base);
  });
});
