import { isValidIsoDate, isValidIsoTimestamp } from './dates';

describe('isValidIsoDate', () => {
  it('accepts real dates in 1900..2999', () => {
    for (const d of ['1900-01-01', '2026-02-28', '2028-02-29', '2999-12-31']) expect(isValidIsoDate(d)).toBe(true);
  });
  it('rejects bad formats, impossible days and out-of-range years (Postgres rejects year 0)', () => {
    for (const d of ['0000-01-01', '1899-12-31', '3000-01-01', '2026-02-29', '2026-13-01', '2026-1-01', '', '2026-01-01T00:00:00Z']) {
      expect(isValidIsoDate(d)).toBe(false);
    }
  });
});

describe('isValidIsoTimestamp', () => {
  it('accepts ISO timestamps with Z or an offset', () => {
    for (const t of ['2026-12-01T09:30:00+02:00', '2026-12-01T07:30:00.123Z', '1900-01-01T00:00:00Z']) expect(isValidIsoTimestamp(t)).toBe(true);
  });
  it('rejects year 0, out-of-range years, impossible days, non-strings and missing offsets', () => {
    for (const t of ['0000-01-01T00:00:00Z', '3000-01-01T00:00:00Z', '2026-02-30T00:00:00Z', '2026-12-01T09:30:00', 'yesterday', 5, null, undefined]) {
      expect(isValidIsoTimestamp(t)).toBe(false);
    }
  });
});
