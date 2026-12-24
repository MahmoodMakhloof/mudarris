'use client';

import Link from 'next/link';
import { useState } from 'react';
import { Button } from '@/components/ui/Button';
import { Pill } from '@/components/ui/Pill';
import { adminFetch } from '@/lib/admin-session';
import { honorificLabel } from '@/lib/labels';
import { lastDayInWords, relativeAr, type TenantStatus } from './format';

/** The owner of an account, as the admin writes to him: on his number when there is one, else by mail. */
export type Owner = { tenantId: string; name: string; honorific: string | null; phone: string | null; email: string | null };

/** «مستر سامي». */
export const calledName = (o: Pick<Owner, 'name' | 'honorific'>) => [o.honorific && honorificLabel(o.honorific), o.name].filter(Boolean).join(' ');

const hello = (o: Owner) => `أهلًا ${calledName(o)}، معاك مدرِس.`;

/**
 * A new teacher's first steps, by the server's keys (CHECKLIST_KEYS), and what to write to one who stopped before each. The words in
 * quotes are the app's own buttons.
 */
const STEPS: Record<string, { label: string; text: string }> = {
  group_created: {
    label: 'يعمل مجموعة',
    text: 'حسابك جاهز، وناقص أول مجموعة: اسمها ومواعيدها وسعرها. لو تحب، ابعتلي جدولك ونعملها سوا في دقيقتين.',
  },
  students_added: {
    label: 'يضيف طلابه',
    text: 'المجموعة اتعملت، وناقص الطلاب. مش لازم تكتبهم واحد واحد: افتح «إضافة قايمة طلاب» والصق الكشف من واتساب أو إكسل.',
  },
  attendance_taken: {
    label: 'يسجّل حضور',
    text: 'طلابك اتضافوا. الحصة الجاية دوس «تسجيل الحضور» من الرئيسية، ومش هتاخد منك دقيقة. لو وقفت في حاجة ابعتلي.',
  },
  invoices_issued: {
    label: 'يبدأ حسابات الشهر',
    text: 'الحضور ماشي تمام. الخطوة الجاية الحسابات: اتأكد إن كل طالب في مجموعته وإن ليها سعر، والتطبيق هيحسب مصروفات الشهر لوحده، وتعرف من «الحسابات» مين دفع ومين لسه.',
  },
  family_code_shared: {
    label: 'يبعت أكواد أولياء الأمور',
    text: 'آخر خطوة: ابعت لأولياء الأمور أكواد المتابعة، يشوفوا بيها الحضور والدرجات والمصروفات بنفسهم، بدل ما يتصلوا يسألوك.',
  },
};
export const stepLabel = (key: string) => STEPS[key]?.label ?? key;

/** To a teacher who stopped before [step]. */
export const newcomerText = (o: Owner, step: string) => `${hello(o)} ${STEPS[step]?.text ?? 'لو وقفت في حاجة ابعتلي وأنا معاك.'}`;

/** To a teacher whose trial or paid period ends (or ended) at [endsAt]. */
export function dueText(o: Owner, status: TenantStatus, endsAt: string, now = Date.now()): string {
  const over = Date.parse(endsAt) <= now;
  const day = lastDayInWords(endsAt);
  if (status === 'trial') {
    return `${hello(o)} التجربة ${over ? 'خلصت' : 'بتخلص'} ${day}. عاملة معاك إيه؟ لو حابب تكمّل، أقولك على الباقات وطرق الدفع.`;
  }
  return `${hello(o)} اشتراكك ${over ? 'خلص' : 'بيخلص'} ${day}. نجدّده؟`;
}

/** wa.me wants the international number without +: 01012345678 -> 201012345678. */
export const waTo = (phone: string, text: string) => `https://wa.me/20${phone.slice(1)}?text=${encodeURIComponent(text)}`;
const mailTo = (email: string, text: string) => `mailto:${email}?subject=${encodeURIComponent('حسابك على مدرِس')}&body=${encodeURIComponent(text)}`;

/** Opens the message, ready to be read and changed before it is sent, and tells the server that he was written to. */
export function Reach({ owner, text, onSent }: { owner: Owner; text: string; onSent: (at: string) => void }) {
  const href = owner.phone ? waTo(owner.phone, text) : owner.email ? mailTo(owner.email, text) : null;
  if (!href) return <span className="text-text-muted">—</span>;
  const sent = () => {
    // A message that was sent is sent, whether or not the note of it arrives.
    adminFetch<{ contactedAt: string }>(`/admin/tenants/${owner.tenantId}/contacted`, { method: 'POST', body: '{}' }).then(
      (r) => onSent(r.contactedAt),
      () => {},
    );
  };
  return (
    <Button
      kind="secondary"
      href={href}
      {...(owner.phone ? { target: '_blank', rel: 'noopener noreferrer' } : {})}
      onClick={sent}
      aria-label={`${owner.phone ? 'واتساب' : 'إيميل'} لـ${calledName(owner)}`}
      className="min-h-11 whitespace-nowrap"
    >
      {owner.phone ? 'واتساب' : 'إيميل'}
    </Button>
  );
}

export type Newcomer = {
  id: string;
  displayName: string;
  honorific: string | null;
  ownerEmail: string | null;
  ownerPhone: string | null;
  createdAt: string;
  lastActivityAt: string | null;
  contactedAt: string | null;
  reached: string[];
};

/** How far a new teacher got: a mark for each first step, the reached ones filled. */
export function Steps({ steps, reached }: { steps: string[]; reached: string[] }) {
  return (
    <span className="inline-flex items-center gap-1.5 align-middle">
      <span aria-hidden="true" className="inline-flex gap-1">
        {steps.map((s) => (
          <span key={s} className={`size-2.5 rounded-pill ${reached.includes(s) ? 'bg-primary' : 'bg-hairline'}`} />
        ))}
      </span>
      <span className="text-[13px] text-text-muted">
        {reached.length} من {steps.length}
      </span>
    </span>
  );
}

const SHOWN = 6;

/** The teachers who signed up this month and stopped before the fifth step: each with the message that gets him moving. */
export function Newcomers({ steps, items }: { steps: string[]; items: Newcomer[] }) {
  const [all, setAll] = useState(false);
  const [sent, setSent] = useState<Record<string, string>>({});
  const shown = all ? items : items.slice(0, SHOWN);
  return (
    <section aria-labelledby="newcomers" className="flex flex-col gap-4">
      <div>
        <h2 id="newcomers" className="flex items-center gap-2 text-[20px] font-bold">
          مدرسين جداد وقفوا في النص <Pill>{items.length}</Pill>
        </h2>
        <p className="text-[14px] text-text-muted">سجّلوا آخر 30 يوم ولسه ماكمّلوش أول خطوات. رسالة منك دلوقتي هي اللي بتفرق.</p>
      </div>
      <ul className="overflow-hidden rounded-card border border-hairline bg-surface">
        {shown.map((n) => {
          const owner: Owner = { tenantId: n.id, name: n.displayName, honorific: n.honorific, phone: n.ownerPhone, email: n.ownerEmail };
          const next = steps.find((s) => !n.reached.includes(s)) ?? steps[0];
          const contacted = sent[n.id] ?? n.contactedAt;
          return (
            <li key={n.id} className="grid grid-cols-[1fr_auto] items-center gap-x-6 gap-y-2.5 border-b border-hairline px-4 py-3.5 last:border-0 md:grid-cols-[1fr_1fr_auto]">
              <div className="flex min-w-0 flex-col gap-0.5">
                <Link href={`/admin/tenants/${n.id}`} className="self-start font-semibold text-text underline underline-offset-4">
                  {calledName(owner)}
                </Link>
                <span className="text-[13px] text-balance text-text-muted">
                  سجّل {relativeAr(n.createdAt)}، آخر نشاط {relativeAr(n.lastActivityAt)}
                </span>
              </div>
              {/* On a phone the message stays beside the name, and what is missing goes under both. */}
              <div className="order-last col-span-2 flex flex-wrap items-center gap-x-3 gap-y-0.5 md:order-none md:col-span-1 md:flex-col md:items-start">
                <Steps steps={steps} reached={n.reached} />
                <span className="text-[14px]">ناقص {stepLabel(next)}</span>
              </div>
              <div className="flex flex-col items-end gap-x-3 gap-y-1 md:flex-row md:items-center md:justify-end">
                {contacted && <span className="text-[13px] text-text-muted">كلّمته {relativeAr(contacted)}</span>}
                <Reach owner={owner} text={newcomerText(owner, next)} onSent={(at) => setSent((s) => ({ ...s, [n.id]: at }))} />
              </div>
            </li>
          );
        })}
      </ul>
      {items.length > SHOWN && !all && (
        <Button kind="ghost" onClick={() => setAll(true)} className="self-start">
          كل الجداد ({items.length})
        </Button>
      )}
    </section>
  );
}

/** The owner's number on a page about him: tap to write to him. */
export function OwnerPhone({ phone }: { phone: string | null }) {
  if (!phone) return <span className="font-normal text-text-muted">مش متسجّل</span>;
  return (
    <a href={`https://wa.me/20${phone.slice(1)}`} target="_blank" rel="noopener noreferrer" dir="ltr" className="underline underline-offset-4">
      {phone}
    </a>
  );
}
