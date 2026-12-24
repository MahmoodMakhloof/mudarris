'use client';

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useRef, useState, type FormEvent } from 'react';
import { AuthTitle, FormAlert, MSG, generalMessage, looksLikeEmail } from '@/components/auth/AuthUi';
import { Button } from '@/components/ui/Button';
import { Field } from '@/components/ui/Field';
import { ApiError } from '@/lib/api';
import { canonicalEgyptPhone } from '@/lib/egypt';
import { HONORIFIC_LABELS, type Honorific } from '@/lib/labels';
import { signup, type SignupInput } from '@/lib/session';
import { SLUG_RE } from '@/lib/slug';
import { SLUG_REASON, useSlugCheck } from '@/lib/use-slug-check';
import { Turnstile, type TurnstileHandle } from '@/lib/turnstile';
import { useAdoptPrefilled } from '@/lib/use-adopt-prefilled';

const ERR = {
  name: 'اكتب اسمك',
  honorific: 'اختار لقبك',
  phone: 'رقم موبايل مصري مظبوط (01xxxxxxxxx)، أو سيبه فاضي',
  emailTaken: 'الإيميل ده متسجل قبل كده',
  slugTaken: 'الرابط ده مستخدم، جرّب غيره',
  terms: 'لازم توافق على الشروط وسياسة الخصوصية',
  captcha: 'التحقق ما نجحش، جرّب تاني',
  captchaPending: 'استنى لحد ما التحقق يخلص',
  validation: 'في بيانات ناقصة أو مش مظبوطة، راجعها وجرّب تاني',
} as const;

type Errors = Partial<Record<'name' | 'honorific' | 'email' | 'password' | 'phone' | 'slug' | 'terms' | 'general', string>>;

// The page prints the title before the name, so it is asked for here and never guessed: nothing is preselected.
const HONORIFICS = Object.keys(HONORIFIC_LABELS) as Honorific[];
const CHIP =
  'inline-flex min-h-12 cursor-pointer items-center justify-center rounded-md border border-hairline bg-surface px-2 ' +
  'font-ui text-[15px] leading-[1.6] font-semibold text-text ' +
  'has-checked:border-primary has-checked:bg-primary has-checked:text-on-primary ' +
  'has-focus-visible:outline-2 has-focus-visible:outline-offset-2 has-focus-visible:outline-focus';

export function SignupForm({ siteKey, referral }: { siteKey: string; referral?: string }) {
  const router = useRouter();
  const turnstile = useRef<TurnstileHandle>(null);
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [phone, setPhone] = useState('');
  const [slug, setSlug] = useState('');
  const [terms, setTerms] = useState(false);
  const [captcha, setCaptcha] = useState<string | null>(null);
  const [errors, setErrors] = useState<Errors>({});
  const [busy, setBusy] = useState(false);
  const { state: slugState, markTaken } = useSlugCheck(slug);
  const form = useRef<HTMLFormElement>(null);
  useAdoptPrefilled(form, (now) => {
    setName(now.text('teacherName'));
    setEmail(now.text('email'));
    setPassword(now.text('password'));
    setPhone(now.text('phone'));
    setSlug(now.text('slug').toLowerCase().trim());
    setTerms(now.checked('acceptTerms'));
  });

  const onToken = useCallback((t: string) => setCaptcha(t), []);
  const onExpire = useCallback(() => setCaptcha(null), []);

  function validate(honorific: Honorific | null): Errors {
    const v: Errors = {};
    if (!name.trim()) v.name = ERR.name;
    if (!honorific) v.honorific = ERR.honorific;
    if (!looksLikeEmail(email)) v.email = MSG.emailInvalid;
    if (password.length < 8) v.password = MSG.passwordShort;
    if (phone.trim() && !canonicalEgyptPhone(phone)) v.phone = ERR.phone;
    if (slug && !SLUG_RE.test(slug)) v.slug = SLUG_REASON.invalid;
    else if (typeof slugState === 'object' && slugState.kind === 'unavailable') v.slug = SLUG_REASON[slugState.reason];
    if (!terms) v.terms = ERR.terms;
    if (siteKey && !captcha && Object.keys(v).length === 0) v.general = ERR.captchaPending;
    return v;
  }

  async function onSubmit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    // Read from the form itself, not from state: a chip tapped before the page finished loading still counts.
    const picked = new FormData(e.currentTarget).get('honorific');
    const honorific = HONORIFICS.find((h) => h === picked) ?? null;
    const v = validate(honorific);
    setErrors(v);
    if (Object.keys(v).length > 0) return;
    setBusy(true);
    const display = name.trim();
    const number = canonicalEgyptPhone(phone);
    const input: SignupInput = {
      email: email.trim(),
      password,
      teacherName: display,
      displayName: display,
      ...(honorific ? { honorific } : {}),
      acceptTerms: true,
      ...(number ? { phone: number } : {}),
      ...(slug ? { slug } : {}),
      ...(referral ? { ref: referral } : {}),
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
    <form ref={form} method="post" noValidate onSubmit={onSubmit} className="flex flex-col gap-5">
      <AuthTitle lead="حسابك جاهز في دقيقة.">ابدأ مجاناً</AuthTitle>
      {errors.general && <FormAlert>{errors.general}</FormAlert>}
      <Field
        label="اسمك زي ما هيظهر للطلاب"
        name="teacherName"
        autoComplete="name"
        required
        maxLength={200}
        hint="الاسم بس، من غير لقب."
        value={name}
        onChange={(e) => setName(e.target.value)}
        error={errors.name}
      />
      <fieldset className="flex flex-col gap-2" aria-describedby={errors.honorific ? 'su-honorific-hint su-honorific-error' : 'su-honorific-hint'}>
        <legend className="mb-2 text-[13px] leading-[1.6] font-semibold">اللقب</legend>
        <div className="grid grid-cols-4 gap-2">
          {HONORIFICS.map((h) => (
            <label key={h} className={CHIP}>
              <input type="radio" name="honorific" value={h} onChange={() => setErrors((cur) => ({ ...cur, honorific: undefined }))} className="sr-only" />
              {HONORIFIC_LABELS[h]}
            </label>
          ))}
        </div>
        <span id="su-honorific-hint" className="text-xs leading-normal text-text-muted">
          بيتكتب قبل اسمك في صفحتك.
        </span>
        {errors.honorific && (
          <span id="su-honorific-error" role="alert" className="text-xs leading-normal text-warn">
            {errors.honorific}
          </span>
        )}
      </fieldset>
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
      <Field
        label="رقم الواتساب بتاعك (اختياري)"
        name="phone"
        type="tel"
        inputMode="tel"
        autoComplete="tel"
        maxLength={40}
        hint="لو نسيت كلمة السر أو وقفت في حاجة، نكلّمك عليه. مش بيظهر في صفحتك."
        value={phone}
        onChange={(e) => setPhone(e.target.value)}
        error={errors.phone}
      />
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
        // The availability note sits at the end of the address line: no empty row waiting for it.
        hint={
          <span className="flex flex-wrap items-baseline justify-between gap-x-3">
            {slug ? <bdi dir="ltr">mudarris.online/{slug}</bdi> : <span>تقدر تختاره بعدين من الإعدادات</span>}
            <span aria-live="polite" data-testid="slug-status">
              {slugStatus}
            </span>
          </span>
        }
        value={slug}
        onChange={(e) => setSlug(e.target.value.toLowerCase().trim())}
        error={errors.slug}
      />
      <div className="flex flex-col gap-2">
        <label className="flex items-start gap-3 text-[14px] leading-[1.8]">
          <input
            type="checkbox"
            name="acceptTerms"
            checked={terms}
            onChange={(e) => setTerms(e.target.checked)}
            aria-invalid={errors.terms ? true : undefined}
            aria-describedby={errors.terms ? 'terms-error' : undefined}
            className="mt-1 size-5 shrink-0 accent-primary"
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
