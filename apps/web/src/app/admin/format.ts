// Display helpers for the admin pages. Western digits always.
import { egpNumber } from '@/lib/plan-labels';

const DATE = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { dateStyle: 'medium' });
const DATETIME = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { dateStyle: 'medium', timeStyle: 'short' });
const DAY = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { weekday: 'long', day: 'numeric', month: 'long' });

/** One, two, three to ten, and more: «يوم»، «يومين»، «3 أيام»، «11 يوم». */
type Counted = [one: string, two: string, few: string, many: string];
const UNITS: [seconds: number, words: Counted][] = [
  [86400, ['يوم', 'يومين', 'أيام', 'يوم']],
  [3600, ['ساعة', 'ساعتين', 'ساعات', 'ساعة']],
  [60, ['دقيقة', 'دقيقتين', 'دقايق', 'دقيقة']],
];
const counted = (n: number, [one, two, few, many]: Counted) => (n === 1 ? one : n === 2 ? two : `${n} ${n <= 10 ? few : many}`);

/** «من 3 أيام», «أمبارح», «دلوقتي», «بكرة», «بعد 5 أيام»: the way a person says it, so it also reads inside a sentence. */
export function relativeAr(iso: string | null, now = Date.now()): string {
  if (!iso) return '—';
  const diff = (Date.parse(iso) - now) / 1000;
  for (const [size, words] of UNITS) {
    if (Math.abs(diff) < size) continue;
    const n = Math.round(Math.abs(diff) / size);
    if (size === 86400 && n === 1) return diff < 0 ? 'أمبارح' : 'بكرة';
    return `${diff < 0 ? 'من' : 'بعد'} ${counted(n, words)}`;
  }
  return 'دلوقتي';
}
export const dateAr = (iso: string | null) => (iso ? DATE.format(new Date(iso)) : '—');
/** The last day of something that ends at [iso]: an end at midnight closes the day before it. */
export const lastDayAr = (iso: string | null) => (iso ? DATE.format(new Date(Date.parse(iso) - 1)) : '—');
/** «الأحد 27 ديسمبر»: the last day of something that ends at [iso], for a message a person reads. */
export const lastDayInWords = (iso: string) => DAY.format(new Date(Date.parse(iso) - 1)).replace('،', '');
export const dateTimeAr = (iso: string) => DATETIME.format(new Date(iso));

export type TenantStatus = 'trial' | 'active' | 'past_due' | 'suspended' | 'cancelled';
export const STATUS_LABEL: Record<TenantStatus, string> = { active: 'نشط', trial: 'تجريبي', past_due: 'متأخر في الدفع', suspended: 'موقوف', cancelled: 'ملغي' };
export const STATUS_TONE = { active: 'ok', trial: 'info', past_due: 'warn', suspended: 'inverse', cancelled: 'neutral' } as const;

/** Staff roles (memberships.role) and membership statuses, in Arabic. Unknown values show as-is. */
export const ROLE_LABEL: Record<string, string> = { owner: 'المالك', supervisor: 'مشرف', cashier: 'كاشير', assistant: 'مساعد' };
export const MEMBER_STATUS_LABEL: Record<string, string> = { active: 'نشط', disabled: 'موقوف' };
export const roleAr = (r: string) => ROLE_LABEL[r] ?? r;
export const memberStatusAr = (s: string) => MEMBER_STATUS_LABEL[s] ?? s;

/** Page numbers to show: a window of up to 7 around the current page, never past the last page. */
export function pageWindow(page: number, pages: number, size = 7): number[] {
  const start = Math.max(1, Math.min(page - Math.floor(size / 2), pages - size + 1));
  const end = Math.min(pages, start + size - 1);
  return Array.from({ length: end - start + 1 }, (_, i) => start + i);
}

// ---- Money, plans and payments (the billing pages)

/** «1,990 ج» from an EGP decimal string ("1990.00"); piastres show only when there are any. */
export function egpAr(egp: string | null | undefined): string {
  return egp === null || egp === undefined ? '—' : `${egpNumber(egp)} ج`;
}
/** Piasters arrive as strings (the API keeps them as bigint). */
export const piastersAr = (p: string) => egpAr(String(Number(p) / 100));

const label = (m: Record<string, string>) => (v: string | null | undefined) => (v ? (m[v] ?? v) : '—');
export const intervalAr = label({ month: 'شهري', year: 'سنوي' });
export const methodAr = label({ cash: 'كاش', bank_transfer: 'تحويل بنكي', instapay: 'إنستا باي', wallet: 'محفظة', card: 'كارت' });
export const paymentKindAr = label({ initial: 'أول اشتراك', renewal: 'تجديد', upgrade: 'ترقية' });

export type PaymentStatus = 'pending' | 'success' | 'failed' | 'refunded';
export const PAYMENT_STATUS_LABEL: Record<PaymentStatus, string> = { pending: 'معلّقة', success: 'اتدفعت', failed: 'فشلت', refunded: 'مرتجعة' };
export const PAYMENT_STATUS_TONE = { pending: 'caution', success: 'ok', failed: 'warn', refunded: 'neutral' } as const;

export type RewardStatus = 'pending' | 'granted' | 'held_fraud' | 'capped';
export const REWARD_STATUS_LABEL: Record<RewardStatus, string> = { pending: 'مستنية', granted: 'اتصرفت', held_fraud: 'موقوفة للمراجعة', capped: 'عدّى الحد' };
export const REWARD_STATUS_TONE = { pending: 'neutral', granted: 'ok', held_fraud: 'warn', capped: 'info' } as const;
export const referralSourceAr = label({ teacher: 'مدرس', family: 'ولي أمر', page: 'صفحة مدرس' });

/** What to tell the admin when a billing action is refused. */
const ERROR: Record<string, string> = {
  extend_trial_not_allowed: 'مدّ التجربة للحسابات التجريبية بس. الحساب ده دفع قبل كده أو ملغي.',
  plan_change_not_allowed: 'مينفعش ينزل لباقة أقل قبل ما المدة المدفوعة تخلص.',
  plan_change_blocked: 'عدد الطلاب أو المساعدين أكبر من حدود الباقة دي.',
  subscription_cancelled: 'الاشتراك ده ملغي.',
  subscription_not_found: 'المدرس ده ملوش اشتراك متسجل.',
  tenant_not_found: 'المدرس ده مش موجود.',
  payment_not_found: 'الدفعة دي مش موجودة.',
  plan_not_found: 'الباقة دي مش موجودة. حدّث الصفحة.',
  plan_name_taken: 'فيه باقة تانية ظاهرة بنفس الاسم. غيّر الاسم، أو اخفي التانية الأول.',
  last_visible_plan: 'دي آخر باقة ظاهرة. اعرض باقة تانية الأول عشان المدرسين يلاقوا حاجة يشتركوا فيها.',
  reward_not_found: 'المكافأة دي مش موجودة.',
  reward_not_held: 'المكافأة دي اتراجعت بالفعل.',
  reward_already_resolved: 'المكافأة دي اتراجعت بالفعل.',
  no_change: 'الحالة دي متسجّلة بالفعل.',
  conflict: 'الطلب ده اتبعت قبل كده ببيانات مختلفة. اقفل الشاشة وابدأ من جديد.',
  validation_failed: 'راجع البيانات وجرّب تاني.',
  rate_limited: 'محاولات كتير. استنى دقيقة وجرّب تاني.',
};
export const errorAr = (code: string) => ERROR[code] ?? 'حصلت مشكلة، جرّب تاني.';
