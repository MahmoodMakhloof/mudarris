import { describe, expect, it } from 'vitest';
import { memberStatusAr, pageWindow, roleAr } from '../src/app/admin/format';

describe('admin format helpers', () => {
  it('pageWindow slides with the current page and stays inside 1..pages', () => {
    expect(pageWindow(1, 3)).toEqual([1, 2, 3]);
    expect(pageWindow(1, 20)).toEqual([1, 2, 3, 4, 5, 6, 7]);
    expect(pageWindow(10, 20)).toEqual([7, 8, 9, 10, 11, 12, 13]);
    expect(pageWindow(20, 20)).toEqual([14, 15, 16, 17, 18, 19, 20]);
  });
  it('role and member status have Arabic labels, unknown values pass through', () => {
    expect(roleAr('owner')).toBe('المالك');
    expect(roleAr('assistant')).toBe('مساعد');
    expect(memberStatusAr('disabled')).toBe('موقوف');
    expect(roleAr('weird')).toBe('weird');
  });
});
