'use client';

import { useCallback, useEffect, useState } from 'react';
import { Button } from '@/components/ui/Button';
import { Card } from '@/components/ui/Card';
import { Pill } from '@/components/ui/Pill';
import { adminFetch } from '@/lib/admin-session';
import { ApiError } from '@/lib/api';
import { dateTimeAr } from '../format';
import { ActionDialog, Alert, CheckField, SettingRow, TextAreaField, linkCls } from '../ui';

type Change = { at: string; action: string; by: string | null; reason: string; version: number | null; asked: boolean | null };
type Consent = {
  asked: boolean;
  version: number;
  /** The oldest text whose yes still counts. */
  acceptedFrom: number;
  text: string;
  texts: { version: number; text: string; createdAt: string }[];
  history: Change[];
};

/** The bounds of `consent_texts.body` (migration 0043). */
const TEXT_MIN = 80;
const TEXT_MAX = 8000;
/** The draft that comes with the system: nobody checked it. */
const DRAFT = 1;

const changeAr = (c: Change): string => (c.action === 'admin.consent_text_added' ? `نص جديد، نسخة رقم ${c.version}` : c.asked ? 'بدأنا نطلب الموافقة' : 'بطّلنا نطلب الموافقة');

function SwitchDialog({ consent, onClose, onSaved }: { consent: Consent; onClose: () => void; onSaved: (c: Consent, say: string) => void }) {
  const ask = !consent.asked;
  return (
    <ActionDialog
      title={ask ? 'طلب موافقة أولياء الأمور' : 'وقف طلب الموافقة'}
      confirm={ask ? 'ابدأ اطلبها' : 'بطّل تطلبها'}
      kind={ask ? 'primary' : 'danger'}
      onClose={onClose}
      onConfirm={async (reason) => {
        const next = await adminFetch<Consent>('/admin/consent', { method: 'PUT', body: JSON.stringify({ asked: ask, reason }) });
        onSaved(next, ask ? 'من دلوقتي بنطلب موافقة ولي الأمر' : 'بطّلنا نطلب الموافقة');
      }}
    >
      {ask ? (
        <>
          <p>من دلوقتي التسجيل من صفحة أي مدرس مش هيتبعت غير بالموافقة، وتطبيق العائلة هيعرض النص على كل ولي أمر ما وافقش لسه.</p>
          {consent.version === DRAFT && <Alert>النص الحالي مسودة جت مع السيستم ومحدش راجعها. ابعته للمحامي، وحط نصه هنا الأول.</Alert>}
        </>
      ) : (
        <p>محدش هيشوف النص تاني. اللي وافقوا، موافقتهم محفوظة زي ما هي، وهترجع تتحسب لو شغّلتها تاني.</p>
      )}
    </ActionDialog>
  );
}

function TextDialog({ consent, onClose, onSaved }: { consent: Consent; onClose: () => void; onSaved: (c: Consent, say: string) => void }) {
  const [text, setText] = useState(consent.text);
  const [askAgain, setAskAgain] = useState(false);
  const length = [...text.trim()].length;
  const fits = length >= TEXT_MIN && length <= TEXT_MAX;
  return (
    <ActionDialog
      wide
      title="تغيير نص الموافقة"
      confirm="احفظ النص"
      ready={fits && text.trim() !== consent.text}
      onClose={onClose}
      onConfirm={async (reason) => {
        const next = await adminFetch<Consent>('/admin/consent/texts', { method: 'POST', body: JSON.stringify({ text, askAgain, reason }) });
        onSaved(next, `النص اتحفظ، نسخة رقم ${next.version}`);
      }}
    >
      <TextAreaField label="النص" value={text} onChange={setText} rows={14} maxLength={TEXT_MAX} error={fits ? undefined : `من ${TEXT_MIN} لـ ${TEXT_MAX.toLocaleString('en-US')} حرف`} />
      <CheckField label="اطلبها تاني من اللي وافقوا قبل كده" checked={askAgain} onChange={setAskAgain} />
      <p>
        {askAgain
          ? 'كل ولي أمر هيشوف النص الجديد ويوافق عليه من الأول، وموافقته القديمة مش هتتحسب.'
          : 'لو غيّرت اللي بيتعمل بالبيانات (نوع جديد، أو حد جديد بيشوفها) لازم تطلبها تاني. لو صلّحت كلمة، مش محتاج.'}
      </p>
    </ActionDialog>
  );
}

/** What a guardian agrees to before a student's data is kept, whether he is asked at all, and who changed either. */
export function ConsentView() {
  const [consent, setConsent] = useState<Consent | null>(null);
  const [failed, setFailed] = useState(false);
  const [open, setOpen] = useState<'switch' | 'text' | null>(null);
  const [saved, setSaved] = useState<string | null>(null);

  const load = useCallback(() => {
    adminFetch<Consent>('/admin/consent').then(
      (c) => {
        setConsent(c);
        setFailed(false);
      },
      (e: unknown) => {
        if (!(e instanceof ApiError && e.status === 401)) setFailed(true);
      },
    );
  }, []);
  useEffect(load, [load]);

  const close = () => setOpen(null);
  const done = (next: Consent, say: string) => {
    setConsent(next);
    setSaved(say);
  };
  const older = consent?.texts.filter((t) => t.version !== consent.version) ?? [];

  return (
    <div className="flex flex-col gap-10">
      <div>
        <h1 className="text-[24px] font-bold">موافقة ولي الأمر</h1>
        <p className="max-w-[70ch] text-[14px] leading-[1.8] text-text-muted">
          النص اللي ولي الأمر بيوافق عليه عشان بيانات ابنه تتسجّل. بيشوفه في صفحة التسجيل، وفي اللينك اللي المدرس بيبعته، وفي تطبيق العائلة.
        </p>
      </div>
      {failed && <Alert>البيانات محمّلتش، حدّث الصفحة</Alert>}
      <p role="status" className={saved ? 'rounded-md bg-ok-soft px-4 py-3 text-ok' : 'sr-only'}>
        {saved}
      </p>
      {consent === null && !failed && <p className="text-text-muted">بنحمّل النص…</p>}

      {consent && (
        <>
          <Card className="p-5">
            <SettingRow
              title="طلب الموافقة"
              pill={consent.asked ? <Pill tone="ok">شغّال</Pill> : <Pill>مش شغّال</Pill>}
              action={consent.asked ? 'بطّل تطلبها' : 'ابدأ اطلبها'}
              onClick={() => setOpen('switch')}
            >
              {consent.asked ? (
                <>
                  كل ولي أمر بيشوف النص ويوافق عليه. اللي مش معاه التطبيق يمضي على{' '}
                  <a href="/consent" target="_blank" rel="noopener" className={linkCls}>
                    ورقة مطبوعة
                  </a>
                  ، والمدرس يسجّلها عنده.
                </>
              ) : (
                'محدش بيتسأل دلوقتي. ابعت النص للمحامي، وبعد ما يوافق عليه شغّلها من هنا.'
              )}
            </SettingRow>
          </Card>

          <section className="flex flex-col gap-4">
            <div className="flex flex-wrap items-end justify-between gap-4">
              <div>
                <h2 className="text-[20px] font-bold">النص الحالي</h2>
                <p className="text-[14px] text-text-muted">
                  نسخة رقم {consent.version}
                  {consent.version === DRAFT && '، مسودة للمحامي'}
                  {consent.acceptedFrom < consent.version && `. اللي وافق من نسخة رقم ${consent.acceptedFrom} مش هيتسأل تاني`}
                </p>
              </div>
              <Button kind="secondary" onClick={() => setOpen('text')}>
                غيّر النص
              </Button>
            </div>
            <Card className="p-5">
              <p data-testid="consent-text" className="max-w-[75ch] text-[15px] leading-[2] whitespace-pre-line">
                {consent.text}
              </p>
            </Card>
          </section>

          {older.length > 0 && (
            <section className="flex flex-col gap-4">
              <h2 className="text-[20px] font-bold">نسخ قديمة</h2>
              <Card className="flex flex-col divide-y divide-hairline px-5 py-1">
                {older.map((t) => (
                  <details key={t.version} className="py-3">
                    <summary className="min-h-11 cursor-pointer content-center text-[15px] font-semibold focus-visible:outline-2 focus-visible:outline-focus">
                      نسخة رقم {t.version}، {dateTimeAr(t.createdAt)}
                    </summary>
                    <p className="max-w-[75ch] py-2 text-[14px] leading-[2] whitespace-pre-line text-text-muted">{t.text}</p>
                  </details>
                ))}
              </Card>
            </section>
          )}

          {consent.history.length > 0 && (
            <section className="flex flex-col gap-4">
              <h2 className="text-[20px] font-bold">آخر التغييرات</h2>
              <Card className="p-5">
                <ol className="flex flex-col divide-y divide-hairline">
                  {consent.history.map((c, i) => (
                    <li key={`${c.at}-${i}`} className="flex flex-col gap-1 py-3 text-[15px] leading-[1.7] first:pt-0 last:pb-0">
                      <p className="font-semibold">{changeAr(c)}</p>
                      <p className="text-[13px] text-text-muted">
                        «{c.reason}»، {c.by ? <bdi>{c.by}</bdi> : 'من سكربت'}، {dateTimeAr(c.at)}
                      </p>
                    </li>
                  ))}
                </ol>
              </Card>
            </section>
          )}

          {open === 'switch' && <SwitchDialog consent={consent} onClose={close} onSaved={done} />}
          {open === 'text' && <TextDialog consent={consent} onClose={close} onSaved={done} />}
        </>
      )}
    </div>
  );
}
