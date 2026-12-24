'use client';

import { useCallback, useEffect, useId, useRef, useState, type FormEvent, type ReactNode, type SelectHTMLAttributes } from 'react';
import { FormAlert, MSG, generalMessage, isRateLimited } from '@/components/auth/AuthUi';
import { CONSENT_ERR, ConsentBox, consentErrors } from '@/components/consent/ConsentBox';
import { Icon } from '@/components/marketing/Icons';
import { Button } from '@/components/ui/Button';
import { Field } from '@/components/ui/Field';
import { Pill } from '@/components/ui/Pill';
import { Select } from '@/components/ui/Select';
import { ApiError, clientFetch } from '@/lib/api';
import { canonicalEgyptPhone } from '@/lib/egypt';
import { gradeLabel, slotLines } from '@/lib/labels';
import { groupPlace, willContact, type PublicScheduleGroup } from '@/lib/page-model';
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
  /** What the guardian agrees to; null while guardians are not asked (/admin/consent). */
  consent: { version: number; text: string } | null;
  /** The groups the page shows; empty while the teacher hides them. */
  groups: PublicScheduleGroup[];
};

type FieldKey = 'name' | 'gradeYear' | 'phone' | 'parentPhone' | 'areaName' | 'exemptionReason' | 'guardianName';
type Errors = Partial<Record<FieldKey | 'agree' | 'general', string>>;

const FIELD_KEYS: readonly FieldKey[] = ['name', 'gradeYear', 'phone', 'parentPhone', 'areaName', 'exemptionReason', 'guardianName'];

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

/** `whatsapp` is his number as wa.me takes it. */
type Teacher = { name: string; gender: 'male' | 'female'; whatsapp?: string | null };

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
}: { label: string; name: string; error?: string; children: ReactNode } & Omit<SelectHTMLAttributes<HTMLSelectElement>, 'name' | 'className'>) {
  const id = useId();
  const errorId = error ? `${id}-error` : undefined;
  return (
    <div className="flex flex-col gap-2">
      <label htmlFor={id} className="text-[13px] leading-[1.6] font-semibold">
        {label}
      </label>
      <Select
        {...rest}
        id={id}
        name={name}
        aria-invalid={error ? true : undefined}
        aria-describedby={errorId}
      >
        {children}
      </Select>
      {error && (
        <span id={errorId} role="alert" className="text-xs leading-normal text-warn">
          {error}
        </span>
      )}
    </div>
  );
}

/** The groups of his grade with their times, and «any of them», which is what is chosen until he picks one. */
function GroupChoice({ groups, value, onChange }: { groups: PublicScheduleGroup[]; value: string; onChange: (id: string) => void }) {
  return (
    <fieldset className="flex flex-col gap-2">
      <legend className="mb-2 text-[13px] leading-[1.6] font-semibold">المجموعة اللي تناسبك</legend>
      <label className="md-pick">
        <input type="radio" name="groupId" value="" checked={value === ''} onChange={() => onChange('')} />
        <span>أي ميعاد</span>
      </label>
      {groups.map((g) => {
        const place = groupPlace(g);
        return (
          <label key={g.id} className="md-pick" data-full={g.full || undefined}>
            <input type="radio" name="groupId" value={g.id} checked={value === g.id} disabled={g.full} onChange={() => onChange(g.id)} />
            <span>
              {slotLines(g.slots).map((l) => (
                <span key={l.range} className="block">
                  <b>{l.days}</b> {l.range}
                </span>
              ))}
              <small>
                {[g.name, place].filter(Boolean).join('، ')}
                {g.full && <Pill className="ms-2">مكتملة</Pill>}
              </small>
            </span>
          </label>
        );
      })}
    </fieldset>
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
  const chosen = useRef(false);
  const [phase, setPhase] = useState<'loading' | 'ready' | 'closed' | 'load-error' | 'done'>('loading');
  const [info, setInfo] = useState<FormInfo | null>(null);
  const [name, setName] = useState('');
  const [gradeYear, setGradeYear] = useState('');
  const [phone, setPhone] = useState('');
  const [parentPhone, setParentPhone] = useState('');
  const [areaName, setAreaName] = useState('');
  const [exemptionReason, setExemptionReason] = useState('');
  /** The group asked for; empty: any. */
  const [groupId, setGroupId] = useState('');
  const [guardian, setGuardian] = useState('');
  const [agree, setAgree] = useState(false);
  const [website, setWebsite] = useState('');
  const [captcha, setCaptcha] = useState<string | null>(null);
  const [errors, setErrors] = useState<Errors>({});
  const [busy, setBusy] = useState(false);

  const base = `/public/t/${encodeURIComponent(slug)}`;

  /** GET the form; records when the token was issued. Returns the info, or null when closed / failed. */
  const loadForm = useCallback(async (): Promise<FormInfo | null> => {
    try {
      const got = await clientFetch<FormInfo>(`${base}/registration-form`);
      // An API from before the groups (0052) sends none.
      const f = { ...got, groups: got.groups ?? [] };
      issuedAt.current = Date.now();
      if (!mounted.current) return null;
      if (!chosen.current) {
        // He came from a group's card on the page: that group and its grade are chosen already.
        chosen.current = true;
        const asked = new URLSearchParams(window.location.search).get('group');
        const g = f.groups.find((x) => x.id === asked && !x.full && f.gradeYears.includes(x.gradeYear));
        if (g) {
          setGradeYear(g.gradeYear);
          setGroupId(g.id);
        }
      }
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
    if (info?.consent) Object.assign(v, consentErrors(guardian, agree));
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
      groupId: groupId || null,
      website,
      ...(info.consent ? { guardianName: collapse(guardian), consentVersion: info.consent.version } : {}),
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
      else if (code === 'consent_changed') {
        // Another text since the form was opened: it is read again before anybody agrees to it.
        setAgree(false);
        await loadForm();
        if (mounted.current) setErrors({ general: CONSENT_ERR.changed });
      }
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
    // Siblings usually share the parent, his phone and the area: keep those. His yes is for each child.
    setAgree(false);
    setName('');
    setGradeYear('');
    setGroupId('');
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
    const phoneText = canonicalEgyptPhone(parentPhone);
    return (
      <div role="status" className="flex flex-col items-start gap-4">
        <span className="md-tp-tile">
          <Icon name="check" size={26} stroke={2.6} />
        </span>
        <div>
          <p className="text-[24px] leading-[1.4] font-bold">وصلنا طلبك</p>
          <p className="mt-1 text-[17px] leading-[1.8] text-text-muted">
            {teacher.name} {willContact(teacher.gender)} المجموعة والميعاد{phoneText && <> على <bdi dir="ltr">{phoneText}</bdi></>}.
          </p>
        </div>
        <div className="flex flex-wrap gap-3">
          {teacher.whatsapp && (
            <Button
              native
              kind="accent"
              href={`https://wa.me/${teacher.whatsapp}?text=${encodeURIComponent(`أهلًا، سجّلت ${collapse(name)} من صفحتك.`)}`}
              rel="noopener"
              target="_blank"
            >
              ابعتله على واتساب
            </Button>
          )}
          <Button kind="ghost" onClick={another}>
            تسجيل طالب تاني
          </Button>
        </div>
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

  const groups = info.groups.filter((g) => g.gradeYear === gradeYear && g.slots.length > 0);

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
      <SelectField
        label="السنة الدراسية"
        name="gradeYear"
        required
        value={gradeYear}
        onChange={(e) => {
          setGradeYear(e.target.value);
          setGroupId('');
        }}
        error={errors.gradeYear}
      >
        <option value="">اختار السنة</option>
        {info.gradeYears.map((g) => (
          <option key={g} value={g}>
            {gradeLabel(g) ?? g}
          </option>
        ))}
      </SelectField>
      {groups.length > 0 && <GroupChoice groups={groups} value={groupId} onChange={setGroupId} />}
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
          label="ظروف خاصة (اختياري)"
          name="exemptionReason"
          value={exemptionReason}
          onChange={(e) => setExemptionReason(e.target.value)}
          error={errors.exemptionReason}
        >
          <option value="">مفيش</option>
          {info.exemptionReasons.map((r) => (
            <option key={r.key} value={r.key}>
              {r.label}
            </option>
          ))}
        </SelectField>
      )}
      {info.consent && (
        <ConsentBox text={info.consent.text} name={guardian} onName={setGuardian} agree={agree} onAgree={setAgree} errors={errors} />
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
