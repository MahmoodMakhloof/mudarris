'use client';

import Link from 'next/link';
import { useRef, useState, type FormEvent } from 'react';
import { AuthTitle, FormAlert, MSG, isRateLimited, looksLikeEmail } from '@/components/auth/AuthUi';
import { Button } from '@/components/ui/Button';
import { Field } from '@/components/ui/Field';
import { ApiError, clientFetch } from '@/lib/api';
import { useAdoptPrefilled } from '@/lib/use-adopt-prefilled';

const SENT = 'لو الإيميل متسجل هيوصلك لينك خلال دقايق';

/** Always the same confirmation, whether or not the email exists (no account enumeration). */
export function ForgotForm() {
  const [email, setEmail] = useState('');
  const [error, setError] = useState<string | undefined>();
  const [general, setGeneral] = useState<string | undefined>();
  const [busy, setBusy] = useState(false);
  const [sent, setSent] = useState(false);
  const form = useRef<HTMLFormElement>(null);
  useAdoptPrefilled(form, (now) => setEmail(now.text('email')));

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setGeneral(undefined);
    if (!looksLikeEmail(email)) {
      setError(MSG.emailInvalid);
      return;
    }
    setError(undefined);
    setBusy(true);
    try {
      await clientFetch<void>('/auth/password-reset/request', { method: 'POST', body: JSON.stringify({ email: email.trim() }) });
      setSent(true);
    } catch (err) {
      // A throttle, a server failure or a network failure is told apart; every 4xx answer reads the same.
      if (isRateLimited(err)) setGeneral(MSG.rateLimited);
      else if (err instanceof ApiError && err.status >= 500) setGeneral(MSG.generic); // nothing was sent
      else if (err instanceof ApiError) setSent(true);
      else setGeneral(MSG.network);
    } finally {
      setBusy(false);
    }
  }

  if (sent) {
    return (
      <div className="flex flex-col gap-6">
        <AuthTitle>شوف إيميلك</AuthTitle>
        <FormAlert tone="ok">{SENT}</FormAlert>
        <p className="text-[14px] leading-[1.8] text-text-muted">
          اللينك بيشتغل مرة واحدة ولوقت قصير. لو ماوصلش، بص في فولدر الرسايل المزعجة أو{' '}
          <button type="button" className="font-semibold text-text underline underline-offset-4" onClick={() => setSent(false)}>
            جرّب تاني
          </button>
          .
        </p>
      </div>
    );
  }

  return (
    <form ref={form} method="post" noValidate onSubmit={onSubmit} className="flex flex-col gap-5">
      <AuthTitle lead="اكتب الإيميل اللي سجلت بيه وهنبعتلك لينك تغيّر منه كلمة السر.">نسيت كلمة السر</AuthTitle>
      {general && <FormAlert>{general}</FormAlert>}
      <Field
        label="الإيميل"
        name="email"
        type="email"
        autoComplete="email"
        inputMode="email"
        required
        value={email}
        onChange={(e) => setEmail(e.target.value)}
        error={error}
      />
      <Button type="submit" loading={busy} block>
        ابعت اللينك
      </Button>
      <p className="text-center text-[14px] text-text-muted">
        <Link href="/login" className="font-semibold text-text underline underline-offset-4">
          ارجع لتسجيل الدخول
        </Link>
      </p>
    </form>
  );
}
