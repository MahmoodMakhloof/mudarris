import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { actionAr } from '../src/app/admin/audit-labels';
import { dateAr, egpAr, errorAr, lastDayAr, lastDayInWords, memberStatusAr, methodAr, pageWindow, piastersAr, relativeAr, roleAr } from '../src/app/admin/format';
import { changeAr, teachersAr, type Change } from '../src/app/admin/plans/plan';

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
  it('money: EGP strings and piasters, piastres shown only when there are any', () => {
    expect(egpAr('3990.00')).toBe('3,990 ج');
    expect(egpAr('199.5')).toBe('199.50 ج');
    expect(egpAr(null)).toBe('—');
    expect(piastersAr('1234500')).toBe('12,345 ج');
    expect(piastersAr('33250')).toBe('332.50 ج');
  });
  it('codes without words of their own never break a page', () => {
    expect(methodAr('cash')).toBe('كاش');
    expect(methodAr('new_method')).toBe('new_method');
    expect(methodAr(null)).toBe('—');
    expect(actionAr('admin.payment_recorded')).toBe('تسجيل دفعة اشتراك');
    expect(actionAr('never.seen')).toBeNull();
    expect(errorAr('never_seen')).toBe('حصلت مشكلة، جرّب تاني.');
  });
  it('every action the API can write to the audit log has words', () => {
    const src = readFileSync(new URL('../../api/src/audit/audit.service.ts', import.meta.url), 'utf8');
    const list = src.slice(src.indexOf('AUDIT_ACTIONS = ['), src.indexOf('] as const'));
    const actions = [...list.matchAll(/^\s*'([a-z_.]+)',$/gm)].map((m) => m[1]);
    expect(actions.length).toBeGreaterThan(60);
    expect(actions.filter((a) => actionAr(a) === null)).toEqual([]);
  });
  it('a plan change says what was and what is now', () => {
    const c = (o: Partial<Change>): Change => ({ at: '2026-12-23T10:00:00.000Z', action: 'admin.plan_updated', by: 'owner@example.com', reason: 'سبب', planName: 'محترف', changes: {}, ...o });
    expect(changeAr(c({ changes: { visible: [true, false], maxStudents: [400, null], priceMonthEgp: ['399.00', '499.00'] } }))).toEqual({
      title: 'باقة محترف',
      lines: ['سعر الشهر من 399 ج لـ499 ج', 'الطلاب من «لحد 400 طالب» لـ«طلاب من غير حد»', 'اتخفت عن المدرسين الجداد'],
    });
    expect(changeAr(c({ action: 'admin.plan_created', planName: 'المدرس', changes: { priceMonthEgp: [null, '250.00'], maxStudents: [null, 200] } }))).toEqual({ title: 'باقة جديدة «المدرس»', lines: ['250 ج في الشهر، لحد 200 طالب'] });
    expect(changeAr(c({ action: 'admin.billing_settings_changed', planName: null, changes: { trialDays: [30, 7], pricesPublic: [false, true] } }))).toEqual({
      title: 'التجربة والموقع',
      lines: ['مدة التجربة من 30 يوم لـ7 أيام', 'الأسعار ظهرت على الموقع'],
    });
  });
  it('who is on a plan, in words', () => {
    expect(teachersAr({ paying: 0, trial: 0, suspended: 0 })).toBe('لسه محدش عليها');
    expect(teachersAr({ paying: 12, trial: 4, suspended: 1 })).toBe('12 مشترك، 4 في التجربة، 1 موقوف');
    expect(teachersAr({ paying: 2, trial: 0, suspended: 0 })).toBe('مشتركين اتنين');
  });
});

it('says how long ago, and how soon, the way a person does', () => {
  const now = Date.parse('2026-12-24T12:00:00Z');
  const at = (hours: number) => relativeAr(new Date(now + hours * 3_600_000).toISOString(), now);
  expect([at(0), at(-0.05), at(-1), at(-2), at(-5), at(-12)]).toEqual(['دلوقتي', 'من 3 دقايق', 'من ساعة', 'من ساعتين', 'من 5 ساعات', 'من 12 ساعة']);
  expect([at(-24), at(-48), at(-96), at(-24 * 27)]).toEqual(['أمبارح', 'من يومين', 'من 4 أيام', 'من 27 يوم']);
  expect([at(24), at(72)]).toEqual(['بكرة', 'بعد 3 أيام']);
  expect(relativeAr(null)).toBe('—');
  expect(lastDayInWords(new Date(2026, 11, 28).toISOString())).toBe('الأحد 27 ديسمبر');
});

it('what ends at midnight is said by the day it closes', () => {
  const midnight = new Date(2027, 0, 24);
  expect(lastDayAr(midnight.toISOString())).toBe(dateAr(new Date(2027, 0, 23, 12).toISOString()));
  expect(lastDayAr(new Date(2027, 0, 24, 15).toISOString())).toBe(dateAr(midnight.toISOString()));
  expect(lastDayAr(null)).toBe('—');
});
