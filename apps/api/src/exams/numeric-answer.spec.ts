import { normalizeNumeric, numericEquals } from './numeric-answer';

describe('numeric answers', () => {
  it('normalizes to reduced rationals', () => {
    expect(normalizeNumeric(' 7 ')).toEqual({ num: 7n, den: 1n });
    expect(normalizeNumeric('0.50')).toEqual({ num: 1n, den: 2n });
    expect(normalizeNumeric('-6/4')).toEqual({ num: -3n, den: 2n });
    expect(normalizeNumeric('-0')).toEqual({ num: 0n, den: 1n });
    expect(normalizeNumeric('۱۲٫۵')).toEqual({ num: 25n, den: 2n });
    expect(normalizeNumeric('−3')).toEqual({ num: -3n, den: 1n });
  });

  it('rejects anything else', () => {
    for (const bad of ['1e3', '', ' ', '7/0', '.5', '5.', '+5', '1/-2', '1.5/2', 'abc', '--1', '1 2']) {
      expect(normalizeNumeric(bad)).toBeNull();
    }
  });

  it('compares exactly', () => {
    expect(numericEquals('٧', ['7'])).toBe(true);
    expect(numericEquals('14/2', ['7.0'])).toBe(true);
    expect(numericEquals('-0,5', ['-1/2'])).toBe(true);
    expect(numericEquals('3', ['1', '3.000'])).toBe(true);
    expect(numericEquals('7.01', ['7'])).toBe(false);
    expect(numericEquals('7/0', ['7'])).toBe(false);
    expect(numericEquals('0.1', ['1/3'])).toBe(false);
    expect(numericEquals('7', [])).toBe(false);
  });
});
