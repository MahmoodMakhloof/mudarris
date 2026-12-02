import { describe, expect, it } from 'vitest';
import { canonicalEgyptPhone } from '../src/lib/egypt';

// Vectors copied verbatim from apps/api/src/common/egypt.spec.ts (the web port must agree with the API).
describe('canonicalEgyptPhone', () => {
  it.each([
    ['+20 101 234 5678', '01012345678'],
    ['٠١٠١٢٣٤٥٦٧٨', '01012345678'],
    ['۰۱۰۱۲۳۴۵۶۷۸', '01012345678'],
    ['0020-1012345678', '01012345678'],
    ['201012345678', '01012345678'],
    ['010 1234 5678', '01012345678'],
    ['01212345678', '01212345678'],
    ['01512345678', '01512345678'],
  ])('%s -> %s', (input, out) => {
    expect(canonicalEgyptPhone(input)).toBe(out);
  });

  it.each(['0131234567', '01312345678', '', 'abc', '0101234567', '010123456789', '+1 101 234 5678', '02 1234 5678'])(
    '%j -> null',
    (input) => {
      expect(canonicalEgyptPhone(input)).toBeNull();
    },
  );
});
