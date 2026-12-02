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

export type TenantStatus = 'trial' | 'active' | 'past_due' | 'suspended';
export const STATUS_LABEL: Record<TenantStatus, string> = { active: 'نشط', trial: 'تجريبي', past_due: 'متأخر في الدفع', suspended: 'موقوف' };
export const STATUS_TONE = { active: 'ok', trial: 'goldOutline', past_due: 'warn', suspended: 'inverse' } as const;
