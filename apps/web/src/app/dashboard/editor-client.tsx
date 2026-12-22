'use client';

import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { MSG, generalMessage, isRateLimited } from '@/components/auth/AuthUi';
import { TeacherPageView } from '@/components/teacher-page/TeacherPageView';
import { Button } from '@/components/ui/Button';
import { Dialog } from '@/components/ui/Dialog';
import { Field } from '@/components/ui/Field';
import { Logo } from '@/components/ui/Logo';
import { ApiError, clientFetch } from '@/lib/api';
import { sendCommands, type CommandResult } from '@/lib/commands';
import { GRADE_LABELS, HONORIFIC_LABELS, type Grade, type Honorific, type Platform } from '@/lib/labels';
import type { Accent } from '@/lib/page-model';
import { authedFetch, getAccessToken, logout } from '@/lib/session';
import { SLUG_RE } from '@/lib/slug';
import { SLUG_REASON, useSlugCheck } from '@/lib/use-slug-check';
import {
  ACCENTS,
  ERR,
  GRADES,
  LIMITS,
  diffForm,
  fieldsFromMessage,
  formFromProfile,
  previewPage,
  type FieldErrors,
  type Form,
  type ProfileDto,
} from './editor-model';
import { LinksEditor } from './links-editor';
import { MediaUpload } from './media-upload';

const MANAGE_SETTINGS = 'manage_settings';

const ACCENT_NAMES: Record<Accent, string> = {
  champagne: 'شمبانيا',
  sapphire: 'أزرق',
  emerald: 'أخضر',
  ruby: 'أحمر',
  amethyst: 'بنفسجي',
  teal: 'فيروزي',
  copper: 'نحاسي',
  graphite: 'رمادي',
};

const TEXT = {
  saved: 'اتحفظ',
  copied: 'اتنسخ',
  saveFailed: 'ما اتحفظش، جرّب تاني',
  busyServer: 'السيرفر مشغول دلوقتي، جرّب تاني بعد شوية',
  slugTaken: 'الرابط ده مستخدم',
  slugReserved: 'الرابط ده محجوز',
  slugLimit: 'غيّرت الرابط كذا مرة قريب. استنى شوية، أو ارجع لواحد من روابطك القديمة.',
  slugFailed: 'ما قدرناش نغيّر الرابط، جرّب تاني',
} as const;

const SELECT_CLASS =
  'w-full min-h-12 px-4 rounded-md border border-hairline bg-surface text-text font-ui text-[15px] ' +
  'focus-visible:outline-none focus-visible:border-focus focus-visible:shadow-[0_0_0_1px_var(--md-focus)]';

const AREA_CLASS =
  'w-full px-4 py-3 rounded-md border border-hairline bg-surface text-text font-ui text-[15px] leading-[1.8] ' +
  'focus-visible:outline-none focus-visible:border-focus focus-visible:shadow-[0_0_0_1px_var(--md-focus)] aria-invalid:border-warn';

type Meta = { slug: string; logoVersion: string | null; coverVersion: string | null };
type Phase = 'loading' | 'error' | 'forbidden' | 'ready';

const mediaUrl = (slug: string, kind: 'logo' | 'cover', v: string | null) => (v ? `/api/public/t/${slug}/media/${kind}?v=${v}` : null);

/** Drops the cached public page(s) so the new content shows at once; best effort (the page also expires in 60 s). */
async function revalidate(previous?: string): Promise<void> {
  try {
    const token = await getAccessToken();
    if (!token) return;
    await clientFetch('/web-api/revalidate', { method: 'POST', accessToken: token, body: JSON.stringify(previous ? { previous } : {}) });
  } catch {
    // ignore
  }
}

function Section({ id, title, children }: { id: string; title: string; children: ReactNode }) {
  return (
    <section aria-labelledby={id} className="flex flex-col gap-5 rounded-card border border-hairline bg-surface p-5 shadow-[var(--md-shadow-card)]">
      <h2 id={id} className="font-display text-[20px] leading-[1.4] font-bold">
        {title}
      </h2>
      {children}
    </section>
  );
}

function Counter({ value, max }: { value: string; max: number }) {
  const n = Array.from(value).length;
  return (
    <span className={`text-xs leading-normal ${n > max ? 'text-warn' : 'text-text-muted'}`} aria-live="off">
      {n}/{max}
    </span>
  );
}

function TextArea({ label, name, value, max, rows, error, onChange }: { label: string; name: string; value: string; max: number; rows: number; error?: string; onChange: (v: string) => void }) {
  const id = `f-${name}`;
  return (
    <div className="flex flex-col gap-2">
      <label htmlFor={id} className="text-[13px] leading-[1.6] font-semibold">
        {label}
      </label>
      <textarea id={id} name={name} rows={rows} value={value} aria-invalid={error ? true : undefined} className={AREA_CLASS} onChange={(e) => onChange(e.target.value)} />
      <div className="flex items-center justify-between gap-3">
        {error ? (
          <span role="alert" className="text-xs leading-normal text-warn">
            {error}
          </span>
        ) : (
          <span />
        )}
        <Counter value={value} max={max} />
      </div>
    </div>
  );
}

function Toggle({ label, hint, checked, onChange }: { label: string; hint?: string; checked: boolean; onChange: (v: boolean) => void }) {
  return (
    <label className="flex min-h-12 items-start gap-3 text-[15px] leading-[1.8]">
      <input type="checkbox" role="switch" checked={checked} onChange={(e) => onChange(e.target.checked)} className="mt-2 size-5 shrink-0 accent-[var(--md-gold)]" />
      <span className="flex flex-col">
        <span className="font-semibold">{label}</span>
        {hint && <span className="text-xs leading-normal text-text-muted">{hint}</span>}
      </span>
    </label>
  );
}

function SubjectsEditor({ subjects, error, onChange }: { subjects: string[]; error?: string; onChange: (s: string[]) => void }) {
  const [draft, setDraft] = useState('');
  const [local, setLocal] = useState<string | null>(null);
  function add() {
    const v = draft.trim();
    if (!v) return;
    if (Array.from(v).length > LIMITS.subject) return setLocal(ERR.tooLong);
    if (subjects.length >= LIMITS.subjects) return setLocal('أقصى عدد مواد 30');
    if (!subjects.includes(v)) onChange([...subjects, v]);
    setDraft('');
    setLocal(null);
  }
  const msg = local ?? error;
  return (
    <div className="flex flex-col gap-2">
      <span className="text-[13px] leading-[1.6] font-semibold">المواد اللي بتدرّسها</span>
      {subjects.length > 0 && (
        <ul className="flex flex-wrap gap-2">
          {subjects.map((s, i) => (
            <li key={`${i}-${s}`} className="inline-flex items-center gap-1 rounded-pill bg-hairline ps-3 text-[13px]">
              {s}
              <button type="button" aria-label={`شيل ${s}`} className="inline-flex size-8 items-center justify-center rounded-pill" onClick={() => onChange(subjects.filter((_, j) => j !== i))}>
                ×
              </button>
            </li>
          ))}
        </ul>
      )}
      <div className="flex gap-2">
        <div className="flex-1">
          <Field
            label="أضف مادة"
            name="subject"
            maxLength={LIMITS.subject}
            value={draft}
            onChange={(e) => setDraft(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter') {
                e.preventDefault();
                add();
              }
            }}
          />
        </div>
        <Button kind="ghost" className="self-end" onClick={add}>
          إضافة
        </Button>
      </div>
      {msg && (
        <span role="alert" className="text-xs leading-normal text-warn">
          {msg}
        </span>
      )}
    </div>
  );
}

export function EditorClient({ welcome }: { welcome: boolean }) {
  const router = useRouter();
  const [phase, setPhase] = useState<Phase>('loading');
  const [meta, setMeta] = useState<Meta | null>(null);
  const [base, setBase] = useState<Form | null>(null);
  const [form, setForm] = useState<Form | null>(null);
  const [errors, setErrors] = useState<FieldErrors>({});
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [showPreview, setShowPreview] = useState(false);
  const [localMedia, setLocalMedia] = useState<{ logo: string | null; cover: string | null }>({ logo: null, cover: null });
  const [slugInput, setSlugInput] = useState('');
  const [slugError, setSlugError] = useState<string | null>(null);
  const [confirmSlug, setConfirmSlug] = useState(false);
  const [renaming, setRenaming] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const toastTimer = useRef<ReturnType<typeof setTimeout> | null>(null);

  const say = useCallback((m: string) => {
    setToast(m);
    if (toastTimer.current) clearTimeout(toastTimer.current);
    toastTimer.current = setTimeout(() => setToast(null), 3500);
  }, []);
  useEffect(
    () => () => {
      if (toastTimer.current) clearTimeout(toastTimer.current);
    },
    [],
  );

  useEffect(() => {
    let live = true;
    (async () => {
      try {
        const [p, me] = await Promise.all([authedFetch<ProfileDto>('/profile'), authedFetch<{ perms?: string[] }>('/auth/me')]);
        if (!live) return;
        if (!me.perms?.includes(MANAGE_SETTINGS)) return setPhase('forbidden');
        const f = formFromProfile(p);
        setMeta({ slug: p.slug, logoVersion: p.logoVersion, coverVersion: p.coverVersion });
        setSlugInput(p.slug);
        setBase(f);
        setForm(f);
        setPhase('ready');
      } catch (e) {
        // A 401 means authedFetch is already sending the user to /login.
        if (live && !(e instanceof ApiError && e.status === 401)) setPhase('error');
      }
    })();
    return () => {
      live = false;
    };
  }, [attempt]);

  const diff = useMemo(() => (base && form ? diffForm(base, form) : null), [base, form]);
  const dirty = !!diff && diff.changes.length > 0;
  const slugDirty = !!meta && slugInput !== meta.slug;

  useEffect(() => {
    if (!dirty && !slugDirty) return;
    const h = (e: BeforeUnloadEvent) => {
      e.preventDefault();
      e.returnValue = '';
    };
    window.addEventListener('beforeunload', h);
    return () => window.removeEventListener('beforeunload', h);
  }, [dirty, slugDirty]);

  const { state: slugState, markTaken } = useSlugCheck(slugDirty ? slugInput : '');

  const set = useCallback(<K extends keyof Form>(k: K, v: Form[K]) => setForm((f) => (f ? { ...f, [k]: v } : f)), []);

  async function onSave() {
    if (!base || !form || !diff) return;
    setErrors(diff.errors);
    if (Object.keys(diff.errors).length > 0 || diff.changes.length === 0) return;
    setBusy(true);
    try {
      const results = await sendCommands(diff.changes.map((c) => c.cmd));
      let nextBase = base;
      const next: FieldErrors = {};
      let failed = false;
      let other = false;
      diff.changes.forEach((c, i) => {
        const r: CommandResult | undefined = results[i];
        // A delete of a link that is already gone is the outcome we wanted.
        if (r?.status === 'applied' || (r?.status === 'rejected' && r.code === 'not_found' && c.cmd.type === 'teacher_link.delete')) {
          nextBase = c.commit(nextBase);
          return;
        }
        failed = true;
        if (r?.status === 'rejected' && r.code === 'validation_failed') {
          if (c.platform) next[`link:${c.platform}`] = ERR.server;
          else Object.assign(next, fieldsFromMessage(r.message ?? ''));
        } else if (r?.status === 'retry') next.general = TEXT.busyServer;
        else other = true;
      });
      setBase(nextBase);
      if (failed) {
        if ((other && !next.general) || Object.keys(next).length === 0) next.general = TEXT.saveFailed;
        setErrors(next);
        return;
      }
      setErrors({});
      say(TEXT.saved);
      void revalidate();
      // The server keeps the name without a typed title («مستر أحمد» is stored as «أحمد» with اللقب = مستر):
      // after a name change, show what it actually stored.
      if (form.displayName.trim() !== base.displayName) {
        try {
          const stored = formFromProfile(await authedFetch<ProfileDto>('/profile'));
          setBase(stored);
          setForm(stored);
        } catch {
          // The save itself succeeded; the next load shows the stored name.
        }
      }
    } catch (e) {
      if (!(e instanceof ApiError && e.status === 401)) setErrors({ general: isRateLimited(e) ? MSG.rateLimited : generalMessage(e) });
    } finally {
      setBusy(false);
    }
  }

  async function onRename() {
    if (!meta) return;
    setRenaming(true);
    setSlugError(null);
    const previous = meta.slug;
    try {
      const r = await authedFetch<{ slug: string }>('/profile/slug', { method: 'PUT', body: JSON.stringify({ slug: slugInput }) });
      setMeta({ ...meta, slug: r.slug });
      setSlugInput(r.slug);
      setConfirmSlug(false);
      say(TEXT.saved);
      void revalidate(previous);
    } catch (e) {
      setConfirmSlug(false);
      if (e instanceof ApiError && e.status === 401) return;
      if (e instanceof ApiError && e.code === 'slug_taken') {
        markTaken(slugInput);
        setSlugError(TEXT.slugTaken);
      } else if (e instanceof ApiError && e.code === 'validation_failed') {
        setSlugError(/reserved/i.test(e.message) ? TEXT.slugReserved : SLUG_REASON.invalid);
      } else if (e instanceof ApiError && e.code === 'slug_change_limit') {
        setSlugError(TEXT.slugLimit);
      } else setSlugError(isRateLimited(e) ? MSG.rateLimited : TEXT.slugFailed);
    } finally {
      setRenaming(false);
    }
  }

  async function copyLink() {
    if (!meta) return;
    try {
      await navigator.clipboard.writeText(`${window.location.origin}/${meta.slug}`);
      say(TEXT.copied);
    } catch {
      // clipboard blocked: the link is visible in the field hint
    }
  }

  const onMediaChanged = (kind: 'logo' | 'cover') => (version: string | null) => {
    setMeta((m) => (m ? { ...m, [kind === 'logo' ? 'logoVersion' : 'coverVersion']: version } : m));
    say(TEXT.saved);
    void revalidate();
  };

  const header = (
    <header className="border-b border-hairline bg-bg">
      <div className="mx-auto flex max-w-6xl items-center justify-between gap-4 px-4 py-3">
        <Logo variant="wordmark" size={36} />
        <Button
          kind="ghost"
          onClick={async () => {
            await logout();
            router.push('/login');
          }}
        >
          تسجيل الخروج
        </Button>
      </div>
    </header>
  );

  if (phase !== 'ready' || !meta || !base || !form || !diff) {
    return (
      <div className="min-h-screen bg-bg text-text">
        {header}
        <div className="mx-auto max-w-xl px-4 py-16 text-center">
          {phase === 'loading' && <p className="text-text-muted">بنحمّل صفحتك…</p>}
          {phase === 'forbidden' && <p className="font-display text-[22px] font-bold">الصفحة دي لصاحب الحساب بس</p>}
          {phase === 'error' && (
            <div className="flex flex-col items-center gap-4">
              <p>{MSG.generic}</p>
              <Button
                onClick={() => {
                  setPhase('loading');
                  setAttempt((n) => n + 1);
                }}
              >
                حاول تاني
              </Button>
            </div>
          )}
        </div>
      </div>
    );
  }

  const e = errors;
  const logoUrl = localMedia.logo ?? mediaUrl(meta.slug, 'logo', meta.logoVersion);
  const coverUrl = localMedia.cover ?? mediaUrl(meta.slug, 'cover', meta.coverVersion);
  const page = previewPage(meta.slug, form, { logoUrl, coverUrl });
  const slugOk = SLUG_RE.test(slugInput) && !(typeof slugState === 'object' && slugState.kind === 'unavailable') && slugState !== 'checking';
  const slugStatus =
    slugError || !slugDirty || slugState === 'idle' || (typeof slugState === 'object' && slugState.kind === 'unknown') ? null : slugState === 'checking' ? (
      <span className="text-text-muted">بنتأكد…</span>
    ) : slugState.kind === 'available' ? (
      <span className="font-semibold text-ok">✓ متاح</span>
    ) : (
      <span className="text-warn">{SLUG_REASON[slugState.reason]}</span>
    );
  const host = typeof window === 'undefined' ? '' : window.location.host;

  return (
    <div className="min-h-screen bg-bg text-text">
      {header}
      <div className="mx-auto max-w-6xl px-4 py-6">
        <div className="mb-4 flex items-center justify-between gap-3">
          <h1 className="font-display text-[28px] leading-[1.3] font-bold">صفحتك</h1>
          <div className="md:hidden">
            <Button kind="ghost" aria-pressed={showPreview} onClick={() => setShowPreview((v) => !v)}>
              {showPreview ? 'رجوع للتعديل' : 'معاينة'}
            </Button>
          </div>
        </div>

        {welcome && (
          <div role="status" className="mb-6 flex flex-col gap-3 rounded-card border border-hairline bg-surface p-5 shadow-[var(--md-shadow-card)]">
            <h2 className="font-display text-[22px] font-bold">أهلاً بيك في مدرّس</h2>
            <p className="text-[15px] leading-[1.8] text-text-muted">صفحتك اتعملت. عدّل بياناتك من هنا، وحمّل التطبيق عشان تدير مجموعاتك وطلابك.</p>
            <div>
              <Button href="/download">حمّل التطبيق</Button>
            </div>
          </div>
        )}

        <div className="grid gap-6 md:grid-cols-2 md:items-start">
          <form
            method="post"
            noValidate
            className={`flex flex-col gap-5 ${showPreview ? 'max-md:hidden' : ''}`}
            onSubmit={(ev) => {
              ev.preventDefault();
              void onSave();
            }}
          >
            <Section id="s-link" title="الرابط">
              <Field
                label="رابط صفحتك"
                name="slug"
                dir="ltr"
                autoComplete="off"
                autoCapitalize="none"
                spellCheck={false}
                maxLength={32}
                className="text-end"
                // The availability note sits at the end of the address line: no empty row waiting for it.
                hint={
                  <span className="flex flex-wrap items-baseline justify-between gap-x-3">
                    <bdi dir="ltr">
                      {host}/{slugInput}
                    </bdi>
                    <span aria-live="polite" data-testid="slug-status">
                      {slugStatus}
                    </span>
                  </span>
                }
                value={slugInput}
                onChange={(ev) => {
                  setSlugInput(ev.target.value.toLowerCase().trim());
                  setSlugError(null);
                }}
                error={slugError ?? (slugDirty && slugInput && !SLUG_RE.test(slugInput) ? SLUG_REASON.invalid : undefined)}
              />
              <div className="flex flex-wrap gap-2">
                <Button kind="ghost" disabled={!slugDirty || !slugOk || renaming} onClick={() => setConfirmSlug(true)}>
                  غيّر الرابط
                </Button>
                <Button kind="ghost" onClick={copyLink}>
                  انسخ الرابط
                </Button>
              </div>
              <p className="text-xs leading-normal text-text-muted">لو غيّرت الرابط، القديم بيفضل يوصّل للجديد، وما حدّش تاني يقدر ياخده 90 يوم.</p>
            </Section>

            <Section id="s-data" title="البيانات">
              <Field
                label="اسمك"
                name="displayName"
                maxLength={LIMITS.displayName}
                autoComplete="off"
                hint="الاسم بس، من غير لقب: اللقب اللي تحت بيتكتب قبله لوحده."
                value={form.displayName}
                onChange={(ev) => set('displayName', ev.target.value)}
                error={e.displayName}
              />
              <div className="flex flex-col gap-2">
                <label htmlFor="f-honorific" className="text-[13px] leading-[1.6] font-semibold">
                  اللقب
                </label>
                <select id="f-honorific" className={SELECT_CLASS} value={form.honorific} onChange={(ev) => set('honorific', ev.target.value as Honorific)}>
                  {(Object.keys(HONORIFIC_LABELS) as Honorific[]).map((h) => (
                    <option key={h} value={h}>
                      {HONORIFIC_LABELS[h]}
                    </option>
                  ))}
                </select>
                {e.honorific && (
                  <span role="alert" className="text-xs leading-normal text-warn">
                    {e.honorific}
                  </span>
                )}
              </div>
              <SubjectsEditor subjects={form.subjects} error={e.subjects} onChange={(s) => set('subjects', s)} />
              <fieldset className="flex flex-col gap-2">
                <legend className="mb-1 text-[13px] leading-[1.6] font-semibold">الصفوف اللي بتدرّسها</legend>
                <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
                  {GRADES.map((g: Grade) => (
                    <label key={g} className="flex min-h-11 items-center gap-2 text-[14px]">
                      <input
                        type="checkbox"
                        className="size-5 accent-[var(--md-gold)]"
                        checked={form.gradesTaught.includes(g)}
                        onChange={(ev) => set('gradesTaught', GRADES.filter((x) => (x === g ? ev.target.checked : form.gradesTaught.includes(x))))}
                      />
                      {GRADE_LABELS[g]}
                    </label>
                  ))}
                </div>
              </fieldset>
              <TextArea label="الشعار (جملة قصيرة)" name="slogan" value={form.slogan} max={LIMITS.slogan} rows={2} error={e.slogan} onChange={(v) => set('slogan', v)} />
              <TextArea label="نبذة عنك" name="bio" value={form.bio} max={LIMITS.bio} rows={6} error={e.bio} onChange={(v) => set('bio', v)} />
              <Field
                label="رقم التواصل"
                name="contactPhone"
                type="tel"
                autoComplete="off"
                inputMode="tel"
                placeholder="01012345678"
                hint="بيظهر لكل اللي يفتح صفحتك. سيبه فاضي لو مش عايز تعرضه."
                value={form.contactPhone}
                onChange={(ev) => set('contactPhone', ev.target.value)}
                error={e.contactPhone}
              />
            </Section>

            <Section id="s-look" title="الشكل">
              <div className="flex flex-col gap-2">
                <span id="accent-label" className="text-[13px] leading-[1.6] font-semibold">
                  لون الصفحة
                </span>
                <div role="radiogroup" aria-label="لون الصفحة" className="flex flex-wrap gap-3">
                  {ACCENTS.map((a) => (
                    <button
                      key={a}
                      type="button"
                      role="radio"
                      aria-checked={form.accent === a}
                      aria-label={ACCENT_NAMES[a]}
                      title={ACCENT_NAMES[a]}
                      data-accent={a}
                      onClick={() => set('accent', a)}
                      className={`inline-flex size-11 items-center justify-center rounded-pill border-2 bg-accent text-on-accent focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus ${form.accent === a ? 'border-text' : 'border-transparent'}`}
                    >
                      {form.accent === a ? '✓' : ''}
                    </button>
                  ))}
                </div>
              </div>
              <MediaUpload
                kind="logo"
                label="اللوجو"
                serverUrl={mediaUrl(meta.slug, 'logo', meta.logoVersion)}
                onPreview={(u) => setLocalMedia((m) => ({ ...m, logo: u }))}
                onChanged={onMediaChanged('logo')}
              />
              <MediaUpload
                kind="cover"
                label="الغلاف"
                serverUrl={mediaUrl(meta.slug, 'cover', meta.coverVersion)}
                onPreview={(u) => setLocalMedia((m) => ({ ...m, cover: u }))}
                onChanged={onMediaChanged('cover')}
              />
            </Section>

            <Section id="s-links" title="الروابط">
              <LinksEditor links={form.links} errors={e} onChange={(p: Platform, v) => set('links', { ...form.links, [p]: v })} />
            </Section>

            <Section id="s-reg" title="التسجيل">
              <Toggle label="التسجيل مفتوح" hint="بيظهر زر «سجّل دلوقتي» في صفحتك" checked={form.registrationOpen} onChange={(v) => set('registrationOpen', v)} />
              <Toggle label="اعرض مواعيد المجموعات" hint="بتظهر في صفحتك بعد الحفظ" checked={form.pageShowSchedule} onChange={(v) => set('pageShowSchedule', v)} />
            </Section>

            <div className="sticky bottom-0 flex flex-col gap-3 border-t border-hairline bg-bg py-3">
              {e.general && (
                <div role="alert" className="rounded-md bg-warn-soft px-4 py-3 text-[14px] leading-[1.8] text-warn">
                  {e.general}
                </div>
              )}
              <Button type="submit" block loading={busy} disabled={!dirty && Object.keys(diff.errors).length === 0}>
                احفظ
              </Button>
            </div>
          </form>

          <div className={showPreview ? '' : 'max-md:hidden'}>
            <p className="mb-2 text-xs leading-normal text-text-muted">معاينة صفحتك (الروابط مش شغالة هنا)</p>
            <div data-testid="preview" className="max-h-[calc(100dvh-8rem)] overflow-auto rounded-card border border-hairline md:sticky md:top-4">
              <TeacherPageView page={page} preview />
            </div>
          </div>
        </div>
      </div>

      <Dialog
        open={confirmSlug}
        onClose={() => setConfirmSlug(false)}
        title="نغيّر رابط صفحتك؟"
        actions={
          <>
            <Button kind="ghost" onClick={() => setConfirmSlug(false)}>
              لأ
            </Button>
            <Button loading={renaming} onClick={onRename}>
              أيوه، غيّره
            </Button>
          </>
        }
      >
        <p className="text-[15px] leading-[1.8]">
          الرابط الجديد: <bdi dir="ltr">{host}/{slugInput}</bdi>. الرابط القديم هيفضل يحوّل للجديد، ومحدش تاني هيقدر ياخده 90 يوم.
        </p>
      </Dialog>

      {toast && (
        <div role="status" aria-live="polite" className="fixed inset-x-4 bottom-20 z-10 mx-auto w-fit max-w-sm rounded-md bg-surface-inverse px-5 py-3 text-[14px] text-on-surface-inverse shadow-[var(--md-shadow-raised)]">
          {toast}
        </div>
      )}
    </div>
  );
}
