'use client';

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useRef, useState, type FormEvent } from 'react';
import { AuthTitle, FormAlert, MSG, generalMessage, looksLikeEmail } from '@/components/auth/AuthUi';
import { Button } from '@/components/ui/Button';
import { Field } from '@/components/ui/Field';
import { ApiError } from '@/lib/api';
import { login, logout } from '@/lib/session';
import { useAdoptPrefilled } from '@/lib/use-adopt-prefilled';

type Errors = { email?: string; password?: string; general?: string };

/** `next` is already reduced to a same-origin path by the page (safeNext). */
export function LoginForm({ next }: { next: string }) {
  const router = useRouter();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [errors, setErrors] = useState<Errors>({});
  const [busy, setBusy] = useState(false);
  const [mustChange, setMustChange] = useState(false);
  const form = useRef<HTMLFormElement>(null);
  useAdoptPrefilled(form, (now) => {
    setEmail(now.text('email'));
    setPassword(now.text('password'));
  });

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    const v: Errors = {};
    if (!looksLikeEmail(email)) v.email = MSG.emailInvalid;
    if (!password) v.password = 'اكتب كلمة السر';
    setErrors(v);
    if (v.email || v.password) return;
    setBusy(true);
    try {
      const r = await login(email.trim(), password);
      if (r.mustChangePassword) {
        // The web has no change-password screen: end this session and send the teacher through the reset email.
        await logout();
        setMustChange(true);
        return;
      }
      router.replace(next);
    } catch (err) {
      if (err instanceof ApiError && err.code === 'invalid_credentials') setErrors({ general: 'الإيميل أو كلمة السر غلط' });
      else if (err instanceof ApiError && err.code === 'validation_failed') setErrors({ email: MSG.emailInvalid });
      else setErrors({ general: generalMessage(err) });
    } finally {
      setBusy(false);
    }
  }

  if (mustChange) {
    return (
      <div className="flex flex-col gap-6">
        <AuthTitle lead="دي كلمة سر مؤقتة. ادخل بيها من تطبيق المدرس وهيطلب منك تختار واحدة جديدة، أو خد لينك على إيميلك.">لازم تغيّر كلمة السر</AuthTitle>
        <Button href="/forgot-password" block>
          ابعتلي لينك تغيير كلمة السر
        </Button>
      </div>
    );
  }

  return (
    <form ref={form} method="post" noValidate onSubmit={onSubmit} className="flex flex-col gap-5">
      <AuthTitle lead="أهلاً بيك تاني.">تسجيل الدخول</AuthTitle>
      {errors.general && <FormAlert>{errors.general}</FormAlert>}
      <Field
        label="الإيميل"
        name="email"
        type="email"
        autoComplete="email"
        inputMode="email"
        required
        value={email}
        onChange={(e) => setEmail(e.target.value)}
        error={errors.email}
      />
      <Field
        label="كلمة السر"
        name="password"
        type="password"
        autoComplete="current-password"
        required
        value={password}
        onChange={(e) => setPassword(e.target.value)}
        error={errors.password}
      />
      <div className="flex justify-end">
        <Link href="/forgot-password" className="text-[14px] text-text-muted underline underline-offset-4 hover:text-text">
          نسيت كلمة السر؟
        </Link>
      </div>
      <Button type="submit" loading={busy} block>
        ادخل
      </Button>
      <p className="text-center text-[14px] text-text-muted">
        لسه معندكش حساب؟{' '}
        {/* Plain <a>: /signup has its own CSP (Turnstile), so it needs a document navigation (P5-CSP-NAV). */}
        {/* eslint-disable-next-line @next/next/no-html-link-for-pages -- deliberate document navigation (P5-CSP-NAV) */}
        <a href="/signup" className="font-semibold text-text underline underline-offset-4">
          ابدأ مجاناً
        </a>
      </p>
    </form>
  );
}
