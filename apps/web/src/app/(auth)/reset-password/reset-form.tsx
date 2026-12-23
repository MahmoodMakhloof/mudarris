'use client';

import { useEffect, useState, type FormEvent } from 'react';
import { AuthTitle, FormAlert, MSG, generalMessage } from '@/components/auth/AuthUi';
import { Button } from '@/components/ui/Button';
import { Field } from '@/components/ui/Field';
import { ApiError, clientFetch } from '@/lib/api';

// Owner decision: the token arrives in the fragment (never sent to any server), is read once on mount, and the
// URL is cleaned with history.replaceState before anything else happens. It then lives in component state only.

const EXPIRED = 'اللينك ناقص أو قديم';
const DONE = 'اتغيرت كلمة السر. افتح التطبيق وادخل بيها.';

type Phase = 'reading' | 'form' | 'expired' | 'done';

export function ResetForm() {
  const [phase, setPhase] = useState<Phase>('reading');
  const [token, setToken] = useState<string | null>(null);
  const [password, setPassword] = useState('');
  const [confirm, setConfirm] = useState('');
  const [errors, setErrors] = useState<{ password?: string; confirm?: string; general?: string }>({});
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    const t = new URLSearchParams(window.location.hash.slice(1)).get('token');
    window.history.replaceState(null, '', '/reset-password');
    // One-time read of a browser-only value (the fragment never reaches the server render).
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setToken(t);
    setPhase(t ? 'form' : 'expired');
  }, []);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    const next: typeof errors = {};
    if (password.length < 8) next.password = MSG.passwordShort;
    else if (password !== confirm) next.confirm = 'كلمتين السر مش زي بعض';
    setErrors(next);
    if (next.password || next.confirm || !token) return;
    setBusy(true);
    try {
      await clientFetch<void>('/auth/password-reset/confirm', {
        method: 'POST',
        body: JSON.stringify({ token, newPassword: password }),
      });
      setToken(null);
      setPhase('done');
    } catch (err) {
      if (err instanceof ApiError && err.code === 'invalid_token') {
        setToken(null);
        setPhase('expired');
      } else if (err instanceof ApiError && err.code === 'validation_failed') {
        setErrors({ password: MSG.passwordShort });
      } else {
        setErrors({ general: generalMessage(err) });
      }
    } finally {
      setBusy(false);
    }
  }

  if (phase === 'reading') return <AuthTitle>كلمة سر جديدة</AuthTitle>;

  if (phase === 'expired') {
    return (
      <div className="flex flex-col gap-6">
        <AuthTitle lead="لينكات تغيير كلمة السر بتشتغل مرة واحدة ولوقت قصير. اطلب لينك جديد.">{EXPIRED}</AuthTitle>
        <Button href="/forgot-password" block>
          اطلب لينك جديد
        </Button>
      </div>
    );
  }

  if (phase === 'done') {
    return (
      <div className="flex flex-col gap-6">
        <AuthTitle>تمام</AuthTitle>
        <FormAlert tone="ok">{DONE}</FormAlert>
        <Button href="/login" kind="ghost" block>
          تسجيل الدخول
        </Button>
      </div>
    );
  }

  return (
    <form method="post" noValidate onSubmit={onSubmit} className="flex flex-col gap-5">
      <AuthTitle lead="اختار كلمة سر جديدة، 8 حروف على الأقل.">كلمة سر جديدة</AuthTitle>
      {errors.general && <FormAlert>{errors.general}</FormAlert>}
      <Field
        label="كلمة السر الجديدة"
        name="newPassword"
        type="password"
        autoComplete="new-password"
        required
        minLength={8}
        value={password}
        onChange={(e) => setPassword(e.target.value)}
        error={errors.password}
      />
      <Field
        label="أكّد كلمة السر"
        name="confirmPassword"
        type="password"
        autoComplete="new-password"
        required
        value={confirm}
        onChange={(e) => setConfirm(e.target.value)}
        error={errors.confirm}
      />
      <Button type="submit" loading={busy} block>
        غيّر كلمة السر
      </Button>
    </form>
  );
}
