import { familyEtag, ifNoneMatchHits } from './family-etag.interceptor';
import { assertFamilyMonth, zFamilyMonthQuery } from './family-query';

describe('familyEtag', () => {
  it('has the f1 format, depends on scope, ignores key order', () => {
    const e = familyEtag('parent', { a: 1, b: { c: 2, d: 3 } });
    expect(e).toMatch(/^"f1\.[A-Za-z0-9_-]{22}"$/);
    expect(familyEtag('parent', { b: { d: 3, c: 2 }, a: 1 })).toBe(e);
    expect(familyEtag('student', { a: 1, b: { c: 2, d: 3 } })).not.toBe(e);
    expect(familyEtag('parent', { a: 2 })).not.toBe(e);
  });
});

describe('ifNoneMatchHits', () => {
  const e = '"f1.abc"';
  it('matches a comma list, ignores W/, honours *', () => {
    expect(ifNoneMatchHits('W/"x", "f1.abc"', e)).toBe(true);
    expect(ifNoneMatchHits('W/"f1.abc"', e)).toBe(true);
    expect(ifNoneMatchHits('*', e)).toBe(true);
    expect(ifNoneMatchHits(undefined, e)).toBe(false);
    expect(ifNoneMatchHits('"other"', e)).toBe(false);
    expect(ifNoneMatchHits('', e)).toBe(false);
  });
});

describe('family month query', () => {
  it('accepts month only; unknown keys fail', () => {
    expect(zFamilyMonthQuery.safeParse({}).success).toBe(true);
    expect(zFamilyMonthQuery.safeParse({ month: '2026-11' }).success).toBe(true);
    expect(zFamilyMonthQuery.safeParse({ month: '2026-13' }).success).toBe(false);
    expect(zFamilyMonthQuery.safeParse({ month: '2026-11', studentId: 'x' }).success).toBe(false);
  });
  it('range is 2020-01 .. current+2', () => {
    expect(() => assertFamilyMonth('2020-01', '2026-11')).not.toThrow();
    expect(() => assertFamilyMonth('2027-01', '2026-11')).not.toThrow();
    expect(() => assertFamilyMonth('2019-12', '2026-11')).toThrow();
    expect(() => assertFamilyMonth('2027-02', '2026-11')).toThrow();
  });
});
