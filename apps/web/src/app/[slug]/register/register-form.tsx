'use client';

import { useCallback, useEffect, useId, useRef, useState, type FormEvent, type ReactNode, type SelectHTMLAttributes } from 'react';
import { FormAlert, MSG, generalMessage, isRateLimited } from '@/components/auth/AuthUi';
import { Button } from '@/components/ui/Button';
import { Field } from '@/components/ui/Field';
import { ApiError, clientFetch } from '@/lib/api';
import { canonicalEgyptPhone } from '@/lib/egypt';
import { gradeLabel } from '@/lib/labels';
import { Turnstile, type TurnstileHandle } from '@/lib/turnstile';

// The public registration form (API: apps/api/src/registrations, docs/SYNC_PROTOCOL.md «Registration endpoints»).
//
// Review Focus 1: the API answers 202 but stores NOTHING when the form token is under 4 s old (bot rule). So a submit
// is held until FILL_WAIT_MS after the token was issued, and an expired/invalid token (400 `formToken:`) is refetched,
// waited on again, and resubmitted once.

/** API minimum is 4 000 ms (FORM_MIN_FILL_MS); 500 ms of margin for clock skew and request latency. */
export const FILL_WAIT_MS = 4_500;

type FormInfo = {
  formToken: string;
  gradeYears: string[];
  exemptionReasons: { key: string; label: string }[];
  turnstileSiteKeyRequired: boolean;
};

type FieldKey = 'name' | 'gradeYear' | 'phone' | 'parentPhone' | 'areaName' | 'exemptionReason';
type Errors = Partial<Record<FieldKey | 'general', string>>;

const FIELD_KEYS: readonly FieldKey[] = ['name', 'gradeYear', 'phone', 'parentPhone', 'areaName', 'exemptionReason'];

const ERR = {
  server: 'القيمة دي مش صحيحة',
  name: 'اكتب اسم الطالب رباعي (من 5 لـ 80 حرف)',
  gradeYear: 'اختار السنة الدراسية',
  phone: 'رقم موبايل مصري مش صحيح',
  parentPhone: 'اكتب رقم موبايل مصري صحيح لولي الأمر',
  areaName: 'اكتب المنطقة (من 2 لـ 60 حرف)',
  captcha: 'اتأكد إنك مش روبوت وجرب تاني',
  captchaPending: 'استنى لحد ما التحقق يخلص',
  tooMany: 'فيه طلبات كتير مستنية لنفس رقم ولي الأمر',
  loadFailed: 'مش قادرين نحمّل الاستمارة دلوقتي',
} as const;

const collapse = (s: string) => s.trim().replace(/\s+/g, ' ');
/** Length in code points, like the API (Postgres char_length). */
const cpLen = (s: string) => [...s].length;

const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, Math.max(0, ms)));

type Teacher = { name: string; gender: 'male' | 'female' };

type Props = {
  slug: string;
  siteKey: string;
  teacher: Teacher;
  /** Rendered instead of the form when the API says the page is closed (404: closed, suspended or unknown). */
  closed: ReactNode;
};

function SelectField({
  label,
  name,
  error,
  children,
  ...rest
}: { label: string; name: string; error?: string; children: ReactNode } & Omit<SelectHTMLAttributes<HTMLSelectElement>, 'name'>) {
  const id = useId();
  const errorId = error ? `${id}-error` : undefined;
  return (
    <div className="flex flex-col gap-2">
      <label htmlFor={id} className="text-[13px] leading-[1.6] font-semibold">
        {label}
      </label>
      <select
        {...rest}
        id={id}
        name={name}
        aria-invalid={error ? true : undefined}
        aria-describedby={errorId}
        className={[
          'w-full min-h-12 px-4 rounded-md border border-hairline bg-surface text-text font-ui text-[15px]',
          'focus-visible:outline-none focus-visible:border-focus focus-visible:shadow-[0_0_0_1px_var(--md-focus)]',
          'aria-invalid:border-warn',
        ].join(' ')}
      >
        {children}
      </select>
      {error && (
        <span id={errorId} role="alert" className="text-xs leading-normal text-warn">
          {error}
        </span>
      )}
    </div>
  );
}

/** `validation_failed` messages are `path: message` lines joined by `; ` (apps/api common/validate.ts). */
function fieldErrors(message: string): Errors {
  const out: Errors = {};
  for (const part of message.split(';')) {
    const key = part.trim().split(':')[0]?.trim() as FieldKey;
    if (FIELD_KEYS.includes(key)) out[key] = ERR.server;
  }
  return out;
}

const isFormTokenError = (e: unknown) => e instanceof ApiError && e.status === 400 && e.message.trim().startsWith('formToken:');

export function RegisterForm({ slug, siteKey, teacher, closed }: Props) {
  const turnstile = useRef<TurnstileHandle>(null);
  const mounted = useRef(true);
  const busyRef = useRef(false);
  const issuedAt = useRef(0);
  const [phase, setPhase] = useState<'loading' | 'ready' | 'closed' | 'load-error' | 'done'>('loading');
  const [info, setInfo] = useState<FormInfo | null>(null);
  const [name, setName] = useState('');
  const [gradeYear, setGradeYear] = useState('');
  const [phone, setPhone] = useState('');
  const [parentPhone, setParentPhone] = useState('');
  const [areaName, setAreaName] = useState('');
  const [exemptionReason, setExemptionReason] = useState('');
  const [website, setWebsite] = useState('');
  const [captcha, setCaptcha] = useState<string | null>(null);
  const [errors, setErrors] = useState<Errors>({});
  const [busy, setBusy] = useState(false);

  const base = `/public/t/${encodeURIComponent(slug)}`;

  /** GET the form; records when the token was issued. Returns the info, or null when closed / failed. */
  const loadForm = useCallback(async (): Promise<FormInfo | null> => {
    try {
      const f = await clientFetch<FormInfo>(`${base}/registration-form`);
      issuedAt.current = Date.now();
      if (!mounted.current) return null;
      setInfo(f);
      setPhase('ready');
      return f;
    } catch (e) {
      if (!mounted.current) return null;
      setPhase(e instanceof ApiError && e.status === 404 ? 'closed' : 'load-error');
      return null;
    }
  }, [base]);

  useEffect(() => {
    mounted.current = true;
    // Fetching the token on mount is the external sync this effect exists for (the fill timer starts here).
    // eslint-disable-next-line react-hooks/set-state-in-effect
    void loadForm();
    return () => {
      mounted.current = false;
    };
  }, [loadForm]);

  const onToken = useCallback((t: string) => setCaptcha(t), []);
  const onExpire = useCallback(() => setCaptcha(null), []);

  function validate(): { errors: Errors; phone: string | null; parentPhone: string | null } {
    const v: Errors = {};
    const n = cpLen(collapse(name));
    if (n < 5 || n > 80) v.name = ERR.name;
    if (!gradeYear || !info?.gradeYears.includes(gradeYear)) v.gradeYear = ERR.gradeYear;
    const p = phone.trim() ? canonicalEgyptPhone(phone) : null;
    if (phone.trim() && !p) v.phone = ERR.phone;
    const pp = canonicalEgyptPhone(parentPhone);
    if (!pp) v.parentPhone = ERR.parentPhone;
    const a = cpLen(collapse(areaName));
    if (a < 2 || a > 60) v.areaName = ERR.areaName;
    if (siteKey && !captcha && Object.keys(v).length === 0) v.general = ERR.captchaPending;
    return { errors: v, phone: p, parentPhone: pp };
  }

  async function post(body: Record<string, unknown>, token: string) {
    // Never send before the API's minimum fill time: it would answer 202 and silently drop the registration.
    await sleep(issuedAt.current + FILL_WAIT_MS - Date.now());
    if (!mounted.current) throw new Error('unmounted');
    return clientFetch<{ status: string }>(`${base}/registrations`, {
      method: 'POST',
      body: JSON.stringify({ ...body, formToken: token }),
    });
  }

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    if (busyRef.current || !info) return;
    const checked = validate();
    setErrors(checked.errors);
    if (Object.keys(checked.errors).length > 0) return;
    busyRef.current = true;
    setBusy(true);
    const body: Record<string, unknown> = {
      name: collapse(name),
      gradeYear,
      phone: checked.phone,
      parentPhone: checked.parentPhone,
      areaName: collapse(areaName),
      exemptionReason: exemptionReason || null,
      website,
      ...(siteKey && captcha ? { turnstileToken: captcha } : {}),
    };
    try {
      try {
        await post(body, info.formToken);
      } catch (err) {
        if (!isFormTokenError(err)) throw err;
        // Expired (2 h) or invalid token: get a new one, wait out its fill time, resubmit ONCE. The Turnstile token is
        // reused: the API rejects the form token before it calls siteverify, so it has not been spent.
        const fresh = await loadForm();
        if (!fresh) return;
        try {
          await post(body, fresh.formToken);
        } catch (again) {
          throw isFormTokenError(again) ? new ApiError(400, 'form_token_retry_failed', 'form token rejected twice') : again;
        }
      }
      if (!mounted.current) return;
      setPhase('done');
    } catch (err) {
      if (!mounted.current) return;
      // A Turnstile token is single-use: every non-2xx outcome gets a fresh challenge.
      turnstile.current?.reset();
      setCaptcha(null);
      const code = err instanceof ApiError ? err.code : '';
      const status = err instanceof ApiError ? err.status : 0;
      if (status === 404) setPhase('closed');
      else if (code === 'captcha_failed') setErrors({ general: ERR.captcha });
      else if (code === 'too_many_pending') setErrors({ general: ERR.tooMany });
      else if (isRateLimited(err)) setErrors({ general: MSG.rateLimited });
      else if (code === 'validation_failed') {
        const f = fieldErrors((err as ApiError).message);
        setErrors(Object.keys(f).length ? f : { general: MSG.generic });
      } else setErrors({ general: generalMessage(err) });
    } finally {
      busyRef.current = false;
      if (mounted.current) setBusy(false);
    }
  }

  function another() {
    // Siblings usually share the parent phone and the area: keep those two.
    setName('');
    setGradeYear('');
    setPhone('');
    setExemptionReason('');
    setWebsite('');
    setCaptcha(null);
    setErrors({});
    setInfo(null);
    setPhase('loading');
    void loadForm();
  }

  if (phase === 'closed') return <>{closed}</>;

  if (phase === 'done') {
    return (
      <div role="status" className="flex flex-col items-start gap-4">
        <p className="font-display text-[22px] leading-[1.4] font-bold">
          وصلنا طلبك ✓ — {teacher.name} {teacher.gender === 'female' ? 'هتتواصل' : 'هيتواصل'} معاك
        </p>
        <Button kind="ghost" onClick={another}>
          تسجيل طالب تاني
        </Button>
      </div>
    );
  }

  if (phase === 'load-error') {
    return (
      <div className="flex flex-col items-start gap-4">
        <FormAlert>{ERR.loadFailed}</FormAlert>
        <Button
          kind="ghost"
          onClick={() => {
            setPhase('loading');
            void loadForm();
          }}
        >
          جرّب تاني
        </Button>
      </div>
    );
  }

  if (phase === 'loading' || !info) {
    return (
      <p role="status" className="text-[14px] text-text-muted">
        بنجهّز الاستمارة…
      </p>
    );
  }

  return (
    <form method="post" noValidate onSubmit={onSubmit} className="relative flex flex-col gap-5">
      {errors.general && <FormAlert>{errors.general}</FormAlert>}
      <Field
        label="اسم الطالب رباعي"
        name="name"
        autoComplete="off"
        required
        maxLength={120}
        value={name}
        onChange={(e) => setName(e.target.value)}
        error={errors.name}
      />
      <SelectField label="السنة الدراسية" name="gradeYear" required value={gradeYear} onChange={(e) => setGradeYear(e.target.value)} error={errors.gradeYear}>
        <option value="">اختار السنة</option>
        {info.gradeYears.map((g) => (
          <option key={g} value={g}>
            {gradeLabel(g) ?? g}
          </option>
        ))}
      </SelectField>
      <Field
        label="موبايل الطالب (اختياري)"
        name="phone"
        type="tel"
        inputMode="tel"
        autoComplete="off"
        maxLength={24}
        placeholder="01xxxxxxxxx"
        value={phone}
        onChange={(e) => setPhone(e.target.value)}
        error={errors.phone}
      />
      <Field
        label="موبايل ولي الأمر"
        name="parentPhone"
        type="tel"
        inputMode="tel"
        autoComplete="tel"
        required
        maxLength={24}
        placeholder="01xxxxxxxxx"
        value={parentPhone}
        onChange={(e) => setParentPhone(e.target.value)}
        error={errors.parentPhone}
      />
      <Field
        label="المنطقة"
        name="areaName"
        autoComplete="off"
        required
        maxLength={80}
        value={areaName}
        onChange={(e) => setAreaName(e.target.value)}
        error={errors.areaName}
      />
      {info.exemptionReasons.length > 0 && (
        <SelectField
          label="سبب إعفاء"
          name="exemptionReason"
          value={exemptionReason}
          onChange={(e) => setExemptionReason(e.target.value)}
          error={errors.exemptionReason}
        >
          <option value="">لا يوجد</option>
          {info.exemptionReasons.map((r) => (
            <option key={r.key} value={r.key}>
              {r.label}
            </option>
          ))}
        </SelectField>
      )}
      {/* Honeypot: off-screen, unfocusable, outside the accessibility tree. A filled value = bot (API drops it). */}
      <div aria-hidden="true" className="absolute -start-[10000px] top-auto size-px overflow-hidden">
        <label>
          website
          <input
            name="website"
            type="text"
            tabIndex={-1}
            autoComplete="off"
            aria-hidden="true"
            value={website}
            onChange={(e) => setWebsite(e.target.value)}
          />
        </label>
      </div>
      <Turnstile ref={turnstile} siteKey={siteKey} onToken={onToken} onExpire={onExpire} />
      <Button type="submit" loading={busy} block kind="accent">
        ابعت الطلب
      </Button>
    </form>
  );
}
