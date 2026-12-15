// Display helpers for the admin pages. Western digits always.
const REL = new Intl.RelativeTimeFormat('ar-EG-u-nu-latn', { numeric: 'auto' });
const DATE = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { dateStyle: 'medium' });
const DATETIME = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { dateStyle: 'medium', timeStyle: 'short' });

export function relativeAr(iso: string | null, now = Date.now()): string {
  if (!iso) return '—';
  const diff = (Date.parse(iso) - now) / 1000;
  const units: [Intl.RelativeTimeFormatUnit, number][] = [['day', 86400], ['hour', 3600], ['minute', 60]];
  for (const [u, s] of units) if (Math.abs(diff) >= s) return REL.format(Math.round(diff / s), u);
  return REL.format(0, 'second');
}
export const dateAr = (iso: string | null) => (iso ? DATE.format(new Date(iso)) : '—');
export const dateTimeAr = (iso: string) => DATETIME.format(new Date(iso));

export type TenantStatus = 'trial' | 'active' | 'past_due' | 'suspended' | 'cancelled';
export const STATUS_LABEL: Record<TenantStatus, string> = { active: 'نشط', trial: 'تجريبي', past_due: 'متأخر في الدفع', suspended: 'موقوف', cancelled: 'ملغي' };
export const STATUS_TONE = { active: 'ok', trial: 'goldOutline', past_due: 'warn', suspended: 'inverse', cancelled: 'neutral' } as const;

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
