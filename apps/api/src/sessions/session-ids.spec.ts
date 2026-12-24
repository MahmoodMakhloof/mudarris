import { classDayId, sessionRowId } from './session-ids';

describe('sessionRowId', () => {
  const s = '0192f3a4-0000-7000-8000-000000000001';
  const g = '0192f3a4-0000-7000-8000-000000000002';

  it('is stable and a v5 uuid', () => {
    const a = sessionRowId('attendance', s, g, '2026-12-01');
    expect(sessionRowId('attendance', s, g, '2026-12-01')).toBe(a);
    expect(a).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
  });

  it('differs by kind, student, group and date', () => {
    const a = sessionRowId('attendance', s, g, '2026-12-01');
    expect(sessionRowId('homework', s, g, '2026-12-01')).not.toBe(a);
    expect(sessionRowId('attendance', g, s, '2026-12-01')).not.toBe(a);
    expect(sessionRowId('attendance', s, g, '2026-12-02')).not.toBe(a);
  });

  it('names a class by its group and day', () => {
    const a = classDayId(g, '2026-12-01');
    expect(a).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-5/);
    expect(classDayId(g.toUpperCase(), '2026-12-01')).toBe(a);
    expect(classDayId(g, '2026-12-02')).not.toBe(a);
    expect(classDayId(s, '2026-12-01')).not.toBe(a);
  });

  it('is case-insensitive for student and group ids', () => {
    const a = sessionRowId('attendance', s, g, '2026-12-01');
    expect(sessionRowId('attendance', s.toUpperCase(), g.toUpperCase(), '2026-12-01')).toBe(a);
  });
});
