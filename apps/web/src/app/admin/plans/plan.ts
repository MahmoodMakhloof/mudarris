// What the plans page reads, and how a change to it reads in words.
import { assistantsLabel, egpNumber, studentsLabel } from '@/lib/plan-labels';

export type Plan = {
  code: string;
  nameAr: string;
  tagline: string;
  recommended: boolean;
  /** False = hidden: nobody new can choose it, whoever is on it keeps renewing it. */
  visible: boolean;
  priceMonthEgp: string;
  priceYearEgp: string;
  maxStudents: number | null;
  maxAssistants: number;
  teachers: { paying: number; trial: number; suspended: number };
};
export type Settings = { trialDays: number; trialPlanCode: string; pricesPublic: boolean };
/** [before, after] per changed field; a new plan has null before. */
export type Change = { at: string; action: string; by: string | null; reason: string; planName: string | null; changes: Record<string, [unknown, unknown]> };

export const TRIAL_MIN = 7;
export const TRIAL_MAX = 90;

export const daysAr = (n: number) => `${n} ${n <= 10 ? 'أيام' : 'يوم'}`;

/** «12 مشترك، 4 في التجربة». */
export function teachersAr(t: Plan['teachers']): string {
  const parts = [
    t.paying && (t.paying === 1 ? 'مشترك واحد' : t.paying === 2 ? 'مشتركين اتنين' : `${t.paying.toLocaleString('en-US')} ${t.paying <= 10 ? 'مشتركين' : 'مشترك'}`),
    t.trial && `${t.trial.toLocaleString('en-US')} في التجربة`,
    t.suspended && `${t.suspended.toLocaleString('en-US')} موقوف`,
  ].filter(Boolean);
  return parts.length ? parts.join('، ') : 'لسه محدش عليها';
}

const egp = (v: unknown) => `${egpNumber(String(v))} ج`;
/** In the order they read; the log keeps them in its own. */
const LINE: Record<string, (from: unknown, to: unknown) => string> = {
  nameAr: (a, b) => `الاسم من «${a}» لـ«${b}»`,
  tagline: () => 'السطر التعريفي',
  priceMonthEgp: (a, b) => `سعر الشهر من ${egp(a)} لـ${egp(b)}`,
  priceYearEgp: (a, b) => `سعر السنة من ${egp(a)} لـ${egp(b)}`,
  maxStudents: (a, b) => `الطلاب من «${studentsLabel(a as number | null)}» لـ«${studentsLabel(b as number | null)}»`,
  maxAssistants: (a, b) => `المساعدين من «${assistantsLabel(a as number)}» لـ«${assistantsLabel(b as number)}»`,
  recommended: (_, b) => (b ? 'بقت الباقة المرشّحة' : 'مابقتش الباقة المرشّحة'),
  visible: (_, b) => (b ? 'ظهرت للمعلّمين' : 'اتخفت عن المعلّمين الجداد'),
  trialDays: (a, b) => `مدة التجربة من ${daysAr(a as number)} لـ${daysAr(b as number)}`,
  trialPlanCode: (a, b) => `باقة التجربة من «${a}» لـ«${b}»`,
  pricesPublic: (_, b) => (b ? 'الأسعار ظهرت على الموقع' : 'الأسعار اتخفت من الموقع'),
};

/** One change in words: what it touched, then each field from and to. */
export function changeAr(c: Change): { title: string; lines: string[] } {
  if (c.action === 'admin.plan_created') {
    const to = (f: string) => c.changes[f]?.[1];
    return { title: `باقة جديدة «${c.planName}»`, lines: [`${egp(to('priceMonthEgp'))} في الشهر، ${studentsLabel(to('maxStudents') as number | null)}`] };
  }
  return { title: c.planName ? `باقة ${c.planName}` : 'التجربة والموقع', lines: Object.keys(LINE).flatMap((f) => (c.changes[f] ? [LINE[f](...c.changes[f])] : [])) };
}
