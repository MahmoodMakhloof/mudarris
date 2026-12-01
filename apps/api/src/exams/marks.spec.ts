import { averageOf, formatMarks, parseMarks, percentOf, zMarks, zPositiveMarks } from './marks';

describe('marks', () => {
  it('validates the wire format', () => {
    expect(zMarks.safeParse('0').success).toBe(true);
    expect(zMarks.safeParse('9999.99').success).toBe(true);
    expect(zMarks.safeParse('5.5').success).toBe(true);
    expect(zMarks.safeParse('10000').success).toBe(false);
    expect(zMarks.safeParse('1.234').success).toBe(false);
    expect(zMarks.safeParse('-1').success).toBe(false);
    expect(zMarks.safeParse(5).success).toBe(false);
    expect(zPositiveMarks.safeParse('0.00').success).toBe(false);
    expect(zPositiveMarks.safeParse('0.01').success).toBe(true);
  });

  it('parses to hundredths and formats with 2 decimals', () => {
    expect(parseMarks('7')).toBe(700n);
    expect(parseMarks('7.5')).toBe(750n);
    expect(parseMarks('0.05')).toBe(5n);
    expect(() => parseMarks('abc')).toThrow();
    expect(formatMarks(750n)).toBe('7.50');
    expect(formatMarks(5n)).toBe('0.05');
    expect(formatMarks(0n)).toBe('0.00');
    expect(formatMarks(999999n)).toBe('9999.99');
  });

  it('computes half-up percentages', () => {
    expect(percentOf(900n, 1000n)).toBe('90.00');
    expect(percentOf(200n, 300n)).toBe('66.67');
    expect(percentOf(100n, 300n)).toBe('33.33');
    expect(percentOf(0n, 0n)).toBe('0.00');
    expect(percentOf(1000n, 1000n)).toBe('100.00');
    expect(percentOf(1n, 800n)).toBe('0.13'); // 0.125 → half-up
  });

  it('averageOf: half-up to 0.01 on hundredths; null when empty', () => {
    expect(averageOf([])).toBeNull();
    expect(averageOf([9000n, 8000n, 7000n])).toBe('80.00');
    expect(averageOf([1n, 2n])).toBe('0.02'); // 1.5 → 2
    expect(averageOf([1n, 1n, 2n])).toBe('0.01'); // 1.33 → 1
    expect(averageOf([1n, 2n, 2n])).toBe('0.02'); // 1.67 → 2
    expect(averageOf([10000n, 9999n])).toBe('100.00'); // 9999.5 → 10000
  });
});
