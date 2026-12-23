'use client';

import { useRouter } from 'next/navigation';
import { useRef, useState, type FormEvent } from 'react';
import { AuthTitle, FormAlert, MSG, generalMessage, isRateLimited } from '@/components/auth/AuthUi';
import { Button } from '@/components/ui/Button';
import { Field } from '@/components/ui/Field';
import { ApiError } from '@/lib/api';
import { adminLogin } from '@/lib/admin-session';
import { useAdoptPrefilled } from '@/lib/use-adopt-prefilled';

/** One message for every login failure: never reveal which of password / code was wrong. */
export const ADMIN_LOGIN_FAILED = 'بيانات الدخول غلط';

export function AdminLoginForm({ next }: { next: string }) {
  const router = useRouter();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [totp, setTotp] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const form = useRef<HTMLFormElement>(null);
  useAdoptPrefilled(form, (now) => {
    setEmail(now.text('email'));
    setPassword(now.text('password'));
    setTotp(now.text('totp').replace(/\D/g, ''));
  });

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await adminLogin(email.trim(), password, totp.trim());
      router.replace(next);
    } catch (err) {
      if (isRateLimited(err)) setError(MSG.rateLimited);
      else if (err instanceof ApiError && err.status < 500) setError(ADMIN_LOGIN_FAILED);
      else setError(generalMessage(err));
    } finally {
      setBusy(false);
    }
  }

  return (
    <form ref={form} method="post" noValidate onSubmit={onSubmit} className="flex flex-col gap-5">
      <AuthTitle>دخول الإدارة</AuthTitle>
      {error && <FormAlert>{error}</FormAlert>}
      <Field label="الإيميل" name="email" type="email" autoComplete="username" inputMode="email" required value={email} onChange={(e) => setEmail(e.target.value)} />
      <Field label="كلمة السر" name="password" type="password" autoComplete="current-password" required value={password} onChange={(e) => setPassword(e.target.value)} />
      <Field
        label="كود التحقق (6 أرقام)"
        name="totp"
        inputMode="numeric"
        autoComplete="one-time-code"
        dir="ltr"
        maxLength={6}
        pattern="[0-9]*"
        required
        value={totp}
        onChange={(e) => setTotp(e.target.value.replace(/\D/g, ''))}
      />
      <Button type="submit" loading={busy} block>
        ادخل
      </Button>
    </form>
  );
}
