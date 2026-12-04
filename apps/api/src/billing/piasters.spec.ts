import { toPiasters } from './piasters';

describe('toPiasters', () => {
  it('converts money strings', () => {
    expect(toPiasters('199.00')).toBe(19900n);
    expect(toPiasters('1990.00')).toBe(199000n);
  });
  it('rejects a bare number', () => {
    expect(() => toPiasters('1990')).toThrow(/money/i);
  });
});
