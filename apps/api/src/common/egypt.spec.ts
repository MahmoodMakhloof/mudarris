import VECTORS from '../../../../packages/mudarris_api/test/fixtures/instapay.vectors.json';
import { canonicalEgyptPhone, canonicalInstapay, GRADES, STAGES, TERMS } from './egypt';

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

describe('canonicalInstapay', () => {
  // The same cases hold the app's own reading of it (packages/mudarris_api).
  it.each(VECTORS as [string, string | null][])('%j -> %j', (input, out) => {
    expect(canonicalInstapay(input)).toBe(out);
  });
});

describe('egypt enums', () => {
  it('has 12 grade keys, each ending in its stage', () => {
    expect(STAGES).toEqual(['primary', 'preparatory', 'secondary']);
    expect(TERMS).toEqual(['term1', 'term2']);
    expect(GRADES).toHaveLength(12);
    for (const g of GRADES) expect(STAGES.some((s) => g.endsWith(`_${s}`))).toBe(true);
  });
});
