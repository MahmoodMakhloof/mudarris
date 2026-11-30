import { formatMoney, maxMoney, minMoney, parseMoney, percentOf, sumMoney, zCommandAmount, zCommandDelta, zMoney, zPositiveMoney, zSignedMoney } from './money';

describe('parseMoney / formatMoney', () => {
  it('converts to piastres and back', () => {
    expect(parseMoney('250')).toBe(25000n);
    expect(parseMoney('0.5')).toBe(50n);
    expect(parseMoney('-1.25')).toBe(-125n);
    expect(formatMoney(8250n)).toBe('82.50');
    expect(formatMoney(-10000n)).toBe('-100.00');
    expect(formatMoney(5n)).toBe('0.05');
  });
  it('throws on malformed values', () => {
    for (const s of ['', 'abc', '1.234', '12345678901', '1e3', ' 1']) expect(() => parseMoney(s)).toThrow();
  });
});

describe('percentOf', () => {
  it('rounds half-up to the pound or the piastre', () => {
    expect(percentOf(25000n, 33, 'pound')).toBe(8300n);
    expect(percentOf(33333n, '10', 'piastre')).toBe(3333n);
    expect(percentOf(12500n, '33', 'pound')).toBe(4100n);
    expect(percentOf(100n, '12.5', 'piastre')).toBe(13n);
  });
});

describe('schemas', () => {
  it('zMoney is a non-negative decimal string', () => {
    expect(zMoney.safeParse('250.00').success).toBe(true);
    expect(zMoney.safeParse('0').success).toBe(true);
    for (const v of [250.5, '-1', '1.234', '', null]) expect(zMoney.safeParse(v).success).toBe(false);
  });
  it('zPositiveMoney rejects zero', () => {
    expect(zPositiveMoney.safeParse('0.00').success).toBe(false);
    expect(zPositiveMoney.safeParse('0.01').success).toBe(true);
  });
  it('zSignedMoney accepts negatives and rejects zero', () => {
    expect(zSignedMoney.safeParse('-5.50').success).toBe(true);
    expect(zSignedMoney.safeParse('5').success).toBe(true);
    expect(zSignedMoney.safeParse('0').success).toBe(false);
    expect(zSignedMoney.safeParse('-0.00').success).toBe(false);
  });
});

describe('malformed inputs never throw and never pass', () => {
  const bad = ['1e2', '-0x', '1.', '.5', ' 1', '1 ', '1.234', '12345678901', 'abc', 'x.y', '', '1e3', 250.5, null, undefined];
  it.each([['zMoney', zMoney], ['zPositiveMoney', zPositiveMoney], ['zSignedMoney', zSignedMoney]] as const)('%s', (_n, schema) => {
    for (const v of bad) expect(schema.safeParse(v).success).toBe(false);
  });
  it('zMoney and zPositiveMoney reject negatives and "-0"', () => {
    for (const v of ['-1', '-0', '-0.00']) {
      expect(zMoney.safeParse(v).success).toBe(false);
      expect(zPositiveMoney.safeParse(v).success).toBe(false);
    }
  });
  it('zSignedMoney rejects "-0"', () => expect(zSignedMoney.safeParse('-0').success).toBe(false));
});

describe('min/max/sum', () => {
  it('works on bigint', () => {
    expect(minMoney(1n, 2n)).toBe(1n);
    expect(maxMoney(1n, 2n)).toBe(2n);
    expect(sumMoney([1n, 2n, 3n])).toBe(6n);
    expect(sumMoney([])).toBe(0n);
  });
  it('M5: command amounts are capped at 1,000,000.00 (deltas by absolute value)', () => {
    expect(zCommandAmount.safeParse('1000000.00').success).toBe(true);
    expect(zCommandAmount.safeParse('1000000').success).toBe(true);
    expect(zCommandAmount.safeParse('1000000.01').success).toBe(false);
    expect(zCommandAmount.safeParse('9999999999.99').success).toBe(false);
    expect(zCommandAmount.safeParse('0').success).toBe(false);
    expect(zCommandDelta.safeParse('-1000000.00').success).toBe(true);
    expect(zCommandDelta.safeParse('-1000000.01').success).toBe(false);
    expect(zCommandDelta.safeParse('1000000.01').success).toBe(false);
    expect(zCommandDelta.safeParse('0').success).toBe(false);
  });
});
