import type { ReactNode } from 'react';
import { ApiError } from '@/lib/api';

// Shared pieces of the auth pages (sign-up, login, forgot and reset password).

export const MSG = {
  rateLimited: 'محاولات كتير، جرّب بعد شوية',
  generic: 'حصلت مشكلة، جرّب تاني كمان شوية',
  network: 'مش قادرين نوصل للسيرفر، اتأكد من النت وجرّب تاني',
  passwordShort: 'كلمة السر لازم 8 حروف على الأقل',
  emailInvalid: 'اكتب إيميل صح',
} as const;

/** True for a 429, whatever the body says. */
export function isRateLimited(e: unknown): boolean {
  return e instanceof ApiError && (e.status === 429 || e.code === 'rate_limited');
}

/** General message for errors a form has no specific mapping for. */
export function generalMessage(e: unknown): string {
  if (isRateLimited(e)) return MSG.rateLimited;
  if (e instanceof ApiError) return MSG.generic;
  return MSG.network;
}

export function looksLikeEmail(v: string): boolean {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(v.trim());
}

export function AuthTitle({ children, lead }: { children: ReactNode; lead?: ReactNode }) {
  return (
    <div className="mb-6 flex flex-col gap-2">
      <h1 className="font-display text-[28px] leading-[1.3] font-bold">{children}</h1>
      {lead && <p className="text-[15px] leading-[1.8] text-text-muted">{lead}</p>}
    </div>
  );
}

export function FormAlert({ children, tone = 'warn' }: { children: ReactNode; tone?: 'warn' | 'ok' }) {
  const cls = tone === 'ok' ? 'bg-ok-soft text-ok' : 'bg-warn-soft text-warn';
  return (
    <div role={tone === 'warn' ? 'alert' : 'status'} className={`rounded-md px-4 py-3 text-[14px] leading-[1.8] ${cls}`}>
      {children}
    </div>
  );
}
