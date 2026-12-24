'use client';

import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { AuthTitle, FormAlert, MSG, generalMessage } from '@/components/auth/AuthUi';
import { CONSENT_ERR, ConsentBox, consentErrors, type ConsentErrors } from '@/components/consent/ConsentBox';
import { Button } from '@/components/ui/Button';
import { Field } from '@/components/ui/Field';
import { ApiError, clientFetch } from '@/lib/api';
import { fetchBuilds, megabytes, type Build } from '@/lib/builds';
import { teacherName } from '@/lib/page-model';

type Consent = { version: number; text: string; status: 'none' | 'given' | 'withdrawn'; at: string | null; guardianName: string | null };
type Welcome = {
  scope: 'parent' | 'student';
  student: { name: string };
  teacher: { displayName: string; honorific: 'mister' | 'ustaz' | 'miss' | 'ustaza'; gender: 'male' | 'female' };
  consent: Consent | null;
};

const WRONG = 'الكود ده مش شغال. راجعه من الرسالة أو من الكارت، أو اطلب كود جديد من المدرس.';
const DAY = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { dateStyle: 'long', timeZone: 'Africa/Cairo' });

/** `#7K3M-9PQ2-XYZA` or `#code=…`: only what a code is made of. */
export function codeFromHash(hash: string): string {
  let raw = hash.replace(/^#/, '').replace(/^code=/, '');
  try {
    raw = decodeURIComponent(raw);
  } catch {
    return '';
  }
  return /^[0-9A-Za-z -]{8,24}$/.test(raw) ? raw.trim().toUpperCase() : '';
}

const isIPhone = () => /iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);

export function ParentWelcome() {
  const [code, setCode] = useState('');
  const [phase, setPhase] = useState<'reading' | 'ask' | 'loading' | 'ready'>('reading');
  const [welcome, setWelcome] = useState<Welcome | null>(null);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async (c: string) => {
    setPhase('loading');
    setError(null);
    try {
      setWelcome(await clientFetch<Welcome>('/public/family/welcome', { method: 'POST', body: JSON.stringify({ code: c }) }));
      setPhase('ready');
    } catch (e) {
      setError(e instanceof ApiError && e.code === 'invalid_code' ? WRONG : generalMessage(e));
      setPhase('ask');
    }
  }, []);

  useEffect(() => {
    // The fragment is only known in the browser. It stays in the address: the parent comes back to this page.
    const c = codeFromHash(window.location.hash);
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setCode(c);
    if (c) void load(c);
    else setPhase('ask');
  }, [load]);

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    const c = codeFromHash(code);
    if (!c) return setError(WRONG);
    window.history.replaceState(null, '', `#${c}`);
    void load(c);
  }

  if (phase === 'reading' || phase === 'loading') {
    return (
      <p role="status" className="text-[15px] text-text-muted">
        ثواني…
      </p>
    );
  }

  if (phase === 'ask' || !welcome) {
    return (
      <form method="post" noValidate onSubmit={onSubmit} className="flex flex-col gap-5">
        <AuthTitle lead="اكتب الكود اللي وصلك من المدرس، أو المكتوب على كارت الطالب.">متابعة ولي الأمر</AuthTitle>
        {error && <FormAlert>{error}</FormAlert>}
        <Field label="الكود" name="code" dir="ltr" autoComplete="off" autoCapitalize="characters" spellCheck={false} maxLength={24} value={code} onChange={(e) => setCode(e.target.value)} />
        <Button type="submit" block>
          متابعة
        </Button>
      </form>
    );
  }

  const parent = welcome.scope === 'parent';
  return (
    <div className="flex flex-col gap-8">
      <AuthTitle lead={`مع ${teacherName(welcome.teacher)}`}>{parent ? `متابعة ${welcome.student.name}` : `أهلاً ${welcome.student.name}`}</AuthTitle>
      {welcome.consent && <Consent code={code} consent={welcome.consent} onChange={(consent) => setWelcome({ ...welcome, consent })} />}
      <GetTheApp code={code} parent={parent} />
    </div>
  );
}

/** The guardian's yes, asked once. Nothing below waits for it: a parent who wants to think first still gets the app. */
function Consent({ code, consent, onChange }: { code: string; consent: Consent; onChange: (c: Consent) => void }) {
  const [name, setName] = useState('');
  const [agree, setAgree] = useState(false);
  const [errors, setErrors] = useState<ConsentErrors & { general?: string }>({});
  const [busy, setBusy] = useState(false);

  if (consent.status === 'given') {
    return (
      <FormAlert tone="ok">
        موافقة ولي الأمر متسجلة{consent.at ? ` من ${DAY.format(new Date(consent.at))}` : ''}. شكراً ليك.
      </FormAlert>
    );
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    const missing = consentErrors(name, agree);
    setErrors(missing);
    if (Object.keys(missing).length || busy) return;
    setBusy(true);
    try {
      const given = await clientFetch<Partial<Consent>>('/public/family/consent', {
        method: 'POST',
        body: JSON.stringify({ code, version: consent.version, guardianName: name.trim() }),
      });
      onChange({ ...consent, ...given });
    } catch (err) {
      if (err instanceof ApiError && err.code === 'consent_changed') {
        // Another text since the page was opened: he reads that one before he agrees.
        const fresh = await clientFetch<Welcome>('/public/family/welcome', { method: 'POST', body: JSON.stringify({ code }) }).catch(() => null);
        setAgree(false);
        setErrors({ general: CONSENT_ERR.changed });
        if (fresh?.consent) onChange(fresh.consent);
      } else setErrors({ general: err instanceof ApiError && err.code === 'validation_failed' ? MSG.generic : generalMessage(err) });
    } finally {
      setBusy(false);
    }
  }

  return (
    <form method="post" noValidate onSubmit={submit} className="flex flex-col gap-5">
      {errors.general && <FormAlert>{errors.general}</FormAlert>}
      <ConsentBox text={consent.text} name={name} onName={setName} agree={agree} onAgree={setAgree} errors={errors} />
      <Button type="submit" block loading={busy}>
        موافق
      </Button>
    </form>
  );
}

function GetTheApp({ code, parent }: { code: string; parent: boolean }) {
  // undefined = still asking which build there is; null = none yet.
  const [build, setBuild] = useState<Build | null | undefined>(undefined);
  const [iPhone, setIPhone] = useState(false);
  const [copied, setCopied] = useState(false);

  useEffect(() => {
    let live = true;
    // eslint-disable-next-line react-hooks/set-state-in-effect -- the kind of phone is only known in the browser
    setIPhone(isIPhone());
    void fetchBuilds().then((b) => live && setBuild(b.family ?? null));
    return () => {
      live = false;
    };
  }, []);

  if (iPhone) {
    return (
      <section className="flex flex-col gap-2">
        <h2 className="text-[20px] font-bold">على الآيفون</h2>
        <p className="text-[15px] leading-[1.8] text-text-muted">
          تطبيق الآيفون لسه مش موجود. {parent ? 'المدرس هيبعتلك الغياب والدرجات والمصاريف على واتساب.' : 'اعرف درجاتك ومواعيدك من المدرس لحد ما ينزل.'} ولو في البيت موبايل أندرويد، افتح عليه نفس الرابط.
        </p>
      </section>
    );
  }

  return (
    <section className="flex flex-col gap-5">
      <h2 className="text-[20px] font-bold">نزّل تطبيق العائلة</h2>
      <ol className="flex flex-col gap-5">
        <li className="flex flex-col gap-3">
          <span className="text-[15px] leading-[1.8]">1. نزّل التطبيق وافتح الملف بعد ما ينزل. لو الموبايل سأل، اسمح للمتصفح يثبّت التطبيقات.</span>
          {build ? (
            <Button href={`/downloads/${build.file}`} native download block>
              تحميل التطبيق ({megabytes(build.bytes)} ميجا)
            </Button>
          ) : (
            <p className="text-[14px] text-text-muted">{build === null ? 'التطبيق هينزل هنا قريباً.' : 'ثواني…'}</p>
          )}
        </li>
        <li className="flex flex-col gap-3">
          <span className="text-[15px] leading-[1.8]">2. اكتب فيه الكود ده:</span>
          <div className="flex items-center justify-between gap-3 rounded-md bg-surface-sunken px-4 py-3">
            <span dir="ltr" className="text-[20px] font-bold tracking-wide select-all" data-testid="code">
              {code}
            </span>
            <button
              type="button"
              className="min-h-11 cursor-pointer bg-transparent px-2 text-[15px] font-semibold text-primary-text"
              onClick={() => {
                void navigator.clipboard?.writeText(code).then(
                  () => setCopied(true),
                  () => {},
                );
              }}
            >
              {copied ? 'اتنسخ' : 'نسخ'}
            </button>
          </div>
        </li>
      </ol>
    </section>
  );
}
