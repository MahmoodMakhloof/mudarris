import { signFormToken, verifyFormToken } from './form-token';

const SECRET = 's'.repeat(32);
const T1 = '0192a6f0-0000-7000-8000-000000000001';
const T2 = '0192a6f0-0000-7000-8000-000000000002';
const NOW = 1_700_000_000_000;

describe('form token', () => {
  const token = signFormToken(SECRET, T1, NOW);

  it('is ok between 4 s and 2 h', () => {
    expect(verifyFormToken(SECRET, token, T1, NOW + 5_000)).toBe('ok');
    expect(verifyFormToken(SECRET, token, T1, NOW + 4_000)).toBe('ok');
    expect(verifyFormToken(SECRET, token, T1, NOW + 2 * 3600_000)).toBe('ok');
  });

  it('is too_fast before 4 s', () => {
    expect(verifyFormToken(SECRET, token, T1, NOW + 1_000)).toBe('too_fast');
    expect(verifyFormToken(SECRET, token, T1, NOW - 10_000)).toBe('too_fast');
  });

  it('expires after 2 h', () => {
    expect(verifyFormToken(SECRET, token, T1, NOW + 2 * 3600_000 + 1_000)).toBe('expired');
  });

  it('is invalid for another tenant, another secret, a flipped byte or garbage', () => {
    expect(verifyFormToken(SECRET, token, T2, NOW + 5_000)).toBe('invalid');
    expect(verifyFormToken('x'.repeat(32), token, T1, NOW + 5_000)).toBe('invalid');
    const [p, sig] = token.split('.');
    const flipped = `${p}.${(sig[0] === 'A' ? 'B' : 'A') + sig.slice(1)}`;
    expect(verifyFormToken(SECRET, flipped, T1, NOW + 5_000)).toBe('invalid');
    const badPayload = `${(p[0] === 'A' ? 'B' : 'A') + p.slice(1)}.${sig}`;
    expect(verifyFormToken(SECRET, badPayload, T1, NOW + 5_000)).toBe('invalid');
    for (const g of ['', 'abc', 'a.b.c', '.', 'a.']) expect(verifyFormToken(SECRET, g, T1, NOW + 5_000)).toBe('invalid');
  });
});
