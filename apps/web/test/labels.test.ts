import { describe, expect, it } from 'vitest';
import { DAY_LABELS, GRADE_LABELS, HONORIFIC_LABELS, PLATFORM_LABELS, formatSlot, formatTime12, gradeLabel } from '@/lib/labels';

// Copied from apps/api/src/common/egypt.ts GRADES (the API's list).
const GRADES = [
  '1st_primary', '2nd_primary', '3rd_primary', '4th_primary', '5th_primary', '6th_primary',
  '1st_preparatory', '2nd_preparatory', '3rd_preparatory',
  '1st_secondary', '2nd_secondary', '3rd_secondary',
] as const;

describe('labels', () => {
  // P0-DIGITS (phase0-rulings): Western digits everywhere on the web; the brief's Arabic-Indic example is overruled.
  it('formatTime12 uses a 12-hour clock with ص/م and Western digits', () => {
    expect(formatTime12('16:00')).toBe('4:00 م');
    expect(formatTime12('09:30')).toBe('9:30 ص');
    expect(formatTime12('00:05')).toBe('12:05 ص');
    expect(formatTime12('12:00')).toBe('12:00 م');
    expect(formatTime12('23:59')).toBe('11:59 م');
  });

  it('formatTime12 never prints Arabic-Indic digits', () => {
    for (let h = 0; h < 24; h++) expect(formatTime12(`${String(h).padStart(2, '0')}:00`)).not.toMatch(/[٠-٩۰-۹]/);
  });

  it('formatSlot derives the end time from time + durationMinutes', () => {
    expect(formatSlot({ day: 'saturday', time: '16:00', durationMinutes: 90 })).toEqual({ day: 'السبت', range: '4:00 م – 5:30 م' });
    expect(formatSlot({ day: 'friday', time: '11:30', durationMinutes: 60 })).toEqual({ day: 'الجمعة', range: '11:30 ص – 12:30 م' });
    // Wraps past midnight instead of printing 24:xx.
    expect(formatSlot({ day: 'monday', time: '23:30', durationMinutes: 60 }).range).toBe('11:30 م – 12:30 ص');
  });

  it('every grade in the API GRADES list has a label', () => {
    for (const g of GRADES) expect(GRADE_LABELS[g]).toBeTruthy();
    expect(Object.keys(GRADE_LABELS).sort()).toEqual([...GRADES].sort());
    expect(GRADE_LABELS['3rd_secondary']).toBe('تالتة ثانوي');
    expect(gradeLabel('unknown_grade')).toBeNull();
  });

  it('honorific, day and platform labels', () => {
    expect(HONORIFIC_LABELS).toEqual({ mister: 'مستر', ustaz: 'أستاذ', miss: 'مس', ustaza: 'أستاذة' });
    expect(DAY_LABELS.monday).toBe('الاتنين');
    expect(Object.keys(DAY_LABELS)).toHaveLength(7);
    expect(PLATFORM_LABELS.x).toBe('إكس');
    expect(Object.keys(PLATFORM_LABELS)).toHaveLength(8);
  });
});
