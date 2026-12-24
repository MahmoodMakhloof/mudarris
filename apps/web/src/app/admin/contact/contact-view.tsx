'use client';

import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { looksLikeEmail } from '@/components/auth/AuthUi';
import { Button } from '@/components/ui/Button';
import { Card } from '@/components/ui/Card';
import type { SiteContact } from '@/content/contact';
import { adminFetch } from '@/lib/admin-session';
import { ApiError } from '@/lib/api';
import { errorAr } from '../format';
import { Alert, TextField, linkCls } from '../ui';

/** As people write an Egyptian number; another country's keeps its code. */
const written = (wa: string | null): string => (wa === null ? '' : wa.startsWith('201') ? wa.slice(1) : `+${wa}`);

/** How whoever is stuck reaches the owner: what mudarris.online/contact shows, and both apps open. */
export function ContactView() {
  const [now, setNow] = useState<SiteContact | null>(null);
  const [whatsapp, setWhatsapp] = useState('');
  const [email, setEmail] = useState('');
  const [failed, setFailed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState(false);

  const show = (c: SiteContact) => {
    setNow(c);
    setWhatsapp(written(c.whatsapp));
    setEmail(c.email);
  };
  const load = useCallback(() => {
    adminFetch<SiteContact>('/admin/contact').then(show, (e: unknown) => {
      if (!(e instanceof ApiError && e.status === 401)) setFailed(true);
    });
  }, []);
  useEffect(load, [load]);

  const changed = now !== null && (whatsapp.trim() !== written(now.whatsapp) || email.trim() !== now.email);
  const badMail = email.trim() !== '' && !looksLikeEmail(email);

  async function save(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    setSaved(false);
    try {
      show(await adminFetch<SiteContact>('/admin/contact', { method: 'PUT', body: JSON.stringify({ whatsapp: whatsapp.trim(), email: email.trim() }) }));
      setSaved(true);
    } catch (x) {
      // The mail was checked here, so what the server refuses is the number.
      setError(x instanceof ApiError && x.code === 'validation_failed' ? 'الرقم مش صح. اكتبه زي 01012345678، ولو من بره مصر ابدأه بـ + وكود الدولة.' : errorAr(x instanceof ApiError ? x.code : 'network'));
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="flex flex-col gap-8">
      <div>
        <h1 className="text-[24px] font-bold">بيانات التواصل</h1>
        <p className="max-w-[70ch] text-[14px] leading-[1.8] text-text-muted">
          اللي المدرس وولي الأمر بيوصلولك بيه. بيظهر في صفحة{' '}
          <a href="/contact" target="_blank" rel="noopener" className={linkCls}>
            «كلّمنا»
          </a>{' '}
          على الموقع، والتطبيقين بيفتحوها من الإعدادات.
        </p>
      </div>
      {failed && <Alert>البيانات محمّلتش، حدّث الصفحة</Alert>}
      {now === null && !failed && <p className="text-text-muted">بنحمّل البيانات…</p>}
      {now && (
        <>
          {now.whatsapp === null && <Alert>مفيش رقم واتساب لسه، فاللي محتاجك قدامه الإيميل بس.</Alert>}
          <Card className="max-w-xl p-5">
            <form noValidate onSubmit={save} className="flex flex-col gap-5">
              <TextField label="رقم الواتساب" value={whatsapp} onChange={setWhatsapp} maxLength={40} inputMode="tel" dir="ltr" hint="زي 01012345678. سيبه فاضي لو مش عايزه يظهر." />
              <TextField label="الإيميل" value={email} onChange={setEmail} maxLength={254} inputMode="email" dir="ltr" error={badMail ? 'اكتب إيميل صح' : undefined} />
              {error && <Alert>{error}</Alert>}
              <div>
                <Button type="submit" loading={busy} disabled={!changed || email.trim() === '' || badMail}>
                  احفظ
                </Button>
              </div>
            </form>
          </Card>
          <p role="status" className={saved ? 'max-w-xl rounded-md bg-ok-soft px-4 py-3 text-ok' : 'sr-only'}>
            {saved && 'اتحفظت، وهتظهر على الموقع خلال دقيقة.'}
          </p>
        </>
      )}
    </div>
  );
}
