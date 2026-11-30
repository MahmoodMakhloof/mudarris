import { DummyDriver, Kysely, PostgresAdapter, PostgresIntrospector, PostgresQueryCompiler } from 'kysely';
import { addMonths, isValidIsoDate, isValidIsoTimestamp, isValidMonth, lastDayOfMonth, monthOf, tenantTodaySql, zMonth } from './dates';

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

describe('month helpers', () => {
  it('validates month keys', () => {
    for (const m of ['2026-01', '2026-12', '1900-01', '2999-12']) expect(isValidMonth(m)).toBe(true);
    for (const m of ['2026-13', '2026-00', '2026-1', '0000-01', '3000-01', '2026-11-01', '']) expect(isValidMonth(m)).toBe(false);
    expect(zMonth.safeParse('2026-11').success).toBe(true);
    expect(zMonth.safeParse('2026-13').success).toBe(false);
  });
  it('monthOf / addMonths / lastDayOfMonth', () => {
    expect(monthOf('2026-11-25')).toBe('2026-11');
    expect(addMonths('2026-12', 1)).toBe('2027-01');
    expect(addMonths('2026-01', -1)).toBe('2025-12');
    expect(addMonths('2026-11', 14)).toBe('2028-01');
    expect(lastDayOfMonth('2028-02')).toBe('2028-02-29');
    expect(lastDayOfMonth('2026-02')).toBe('2026-02-28');
    expect(lastDayOfMonth('2026-11')).toBe('2026-11-30');
  });
});

describe('tenantTodaySql', () => {
  const db = new Kysely<unknown>({
    dialect: { createAdapter: () => new PostgresAdapter(), createDriver: () => new DummyDriver(), createIntrospector: (k) => new PostgresIntrospector(k), createQueryCompiler: () => new PostgresQueryCompiler() },
  });
  it('builds a tz-aware date fragment', () => {
    const q = tenantTodaySql('Africa/Cairo', '2026-11-24T22:00:00Z').compile(db);
    expect(q.sql).toBe('((coalesce($1::timestamptz, now())) at time zone $2)::date');
    expect(q.parameters).toEqual(['2026-11-24T22:00:00Z', 'Africa/Cairo']);
  });
});
