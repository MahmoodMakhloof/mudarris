'use client';

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useRef, useState, type FormEvent } from 'react';
import { AuthTitle, FormAlert, MSG, generalMessage, looksLikeEmail } from '@/components/auth/AuthUi';
import { Button } from '@/components/ui/Button';
import { Field } from '@/components/ui/Field';
import { ApiError } from '@/lib/api';
import { signup, type SignupInput } from '@/lib/session';
import { SLUG_RE } from '@/lib/slug';
import { SLUG_REASON, useSlugCheck } from '@/lib/use-slug-check';
import { Turnstile, type TurnstileHandle } from '@/lib/turnstile';

const ERR = {
  name: 'اكتب اسمك',
  emailTaken: 'الإيميل ده متسجل قبل كده',
  slugTaken: 'الرابط ده مستخدم، جرّب غيره',
  terms: 'لازم توافق على الشروط وسياسة الخصوصية',
  captcha: 'التحقق ما نجحش، جرّب تاني',
  captchaPending: 'استنى لحد ما التحقق يخلص',
  validation: 'في بيانات ناقصة أو مش مظبوطة، راجعها وجرّب تاني',
} as const;

type Errors = Partial<Record<'name' | 'email' | 'password' | 'slug' | 'terms' | 'general', string>>;

export function SignupForm({ siteKey }: { siteKey: string }) {
  const router = useRouter();
  const turnstile = useRef<TurnstileHandle>(null);
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [slug, setSlug] = useState('');
  const [terms, setTerms] = useState(false);
  const [captcha, setCaptcha] = useState<string | null>(null);
  const [errors, setErrors] = useState<Errors>({});
  const [busy, setBusy] = useState(false);
  const { state: slugState, markTaken } = useSlugCheck(slug);

  const onToken = useCallback((t: string) => setCaptcha(t), []);
  const onExpire = useCallback(() => setCaptcha(null), []);

  function validate(): Errors {
    const v: Errors = {};
    if (!name.trim()) v.name = ERR.name;
    if (!looksLikeEmail(email)) v.email = MSG.emailInvalid;
    if (password.length < 8) v.password = MSG.passwordShort;
    if (slug && !SLUG_RE.test(slug)) v.slug = SLUG_REASON.invalid;
    else if (typeof slugState === 'object' && slugState.kind === 'unavailable') v.slug = SLUG_REASON[slugState.reason];
    if (!terms) v.terms = ERR.terms;
    if (siteKey && !captcha && Object.keys(v).length === 0) v.general = ERR.captchaPending;
    return v;
  }

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    const v = validate();
    setErrors(v);
    if (Object.keys(v).length > 0) return;
    setBusy(true);
    const display = name.trim();
    const input: SignupInput = {
      email: email.trim(),
      password,
      teacherName: display,
      displayName: display,
      acceptTerms: true,
      ...(slug ? { slug } : {}),
      ...(siteKey && captcha ? { turnstileToken: captcha } : {}),
    };
    try {
      await signup(input);
      router.push('/dashboard?welcome=1');
    } catch (err) {
      // A Turnstile token is single-use: any failed submit spends it, so always get a fresh one.
      turnstile.current?.reset();
      setCaptcha(null);
      const code = err instanceof ApiError ? err.code : '';
      if (code === 'email_taken') setErrors({ email: ERR.emailTaken });
      else if (code === 'slug_taken') {
        markTaken(slug);
        setErrors({ slug: ERR.slugTaken });
      } else if (code === 'captcha_failed') setErrors({ general: ERR.captcha });
      else if (code === 'validation_failed') setErrors({ general: ERR.validation });
      else setErrors({ general: generalMessage(err) });
      setBusy(false);
    }
  }

  const slugStatus =
    slugState === 'idle' || (typeof slugState === 'object' && slugState.kind === 'unknown') ? null : slugState === 'checking' ? (
      <span className="text-text-muted">بنتأكد…</span>
    ) : slugState.kind === 'available' ? (
      <span className="font-semibold text-ok">✓ متاح</span>
    ) : (
      <span className="text-warn">{SLUG_REASON[slugState.reason]}</span>
    );

  return (
    <form method="post" noValidate onSubmit={onSubmit} className="flex flex-col gap-5">
      <AuthTitle lead="حسابك جاهز في دقيقة.">ابدأ مجاناً</AuthTitle>
      {errors.general && <FormAlert>{errors.general}</FormAlert>}
      <Field
        label="اسمك زي ما هيظهر للطلاب"
        name="teacherName"
        autoComplete="name"
        required
        maxLength={200}
        hint="الاسم بس، من غير لقب: أستاذ أو مستر أو ميس بتختاره بعدين من صفحتك."
        value={name}
        onChange={(e) => setName(e.target.value)}
        error={errors.name}
      />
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
        autoComplete="new-password"
        required
        minLength={8}
        hint="8 حروف على الأقل"
        value={password}
        onChange={(e) => setPassword(e.target.value)}
        error={errors.password}
      />
      <div className="flex flex-col gap-2">
        <Field
          label="رابط صفحتك (اختياري)"
          name="slug"
          dir="ltr"
          autoComplete="off"
          autoCapitalize="none"
          spellCheck={false}
          maxLength={32}
          placeholder="mr-sami"
          className="text-end"
          hint={slug ? <bdi dir="ltr">mudarris.online/{slug}</bdi> : 'تقدر تختاره بعدين من الإعدادات'}
          value={slug}
          onChange={(e) => setSlug(e.target.value.toLowerCase().trim())}
          error={errors.slug}
        />
        <p aria-live="polite" className="min-h-5 text-xs leading-normal" data-testid="slug-status">
          {slugStatus}
        </p>
      </div>
      <div className="flex flex-col gap-2">
        <label className="flex items-start gap-3 text-[14px] leading-[1.8]">
          <input
            type="checkbox"
            name="acceptTerms"
            checked={terms}
            onChange={(e) => setTerms(e.target.checked)}
            aria-invalid={errors.terms ? true : undefined}
            aria-describedby={errors.terms ? 'terms-error' : undefined}
            className="mt-1 size-5 shrink-0 accent-gold"
          />
          <span>
            موافق على{' '}
            <Link href="/terms" target="_blank" rel="noopener" className="font-semibold underline underline-offset-4">
              الشروط
            </Link>{' '}
            و
            <Link href="/privacy" target="_blank" rel="noopener" className="font-semibold underline underline-offset-4">
              سياسة الخصوصية
            </Link>
          </span>
        </label>
        {errors.terms && (
          <span id="terms-error" role="alert" className="text-xs leading-normal text-warn">
            {errors.terms}
          </span>
        )}
      </div>
      <Turnstile ref={turnstile} siteKey={siteKey} onToken={onToken} onExpire={onExpire} />
      <Button type="submit" loading={busy} block>
        أنشئ حسابي
      </Button>
      <p className="text-center text-[14px] text-text-muted">
        عندك حساب؟{' '}
        <Link href="/login" className="font-semibold text-text underline underline-offset-4">
          ادخل
        </Link>
      </p>
    </form>
  );
}
