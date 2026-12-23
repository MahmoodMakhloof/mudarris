'use client';

import { useState } from 'react';
import { adminFetch } from '@/lib/admin-session';
import { ApiError } from '@/lib/api';
import { westernDigits } from '@/lib/egypt';
import { yearlyGift } from '@/lib/plan-labels';
import { ActionDialog, Alert, CheckField, TextField, intWithin } from '../ui';
import type { Plan } from './plan';

/** "399.00" as someone would type it: «399», «99.50». */
const typed = (egp: string) => (Number.isInteger(Number(egp)) ? String(Number(egp)) : egp);
/** An amount the API takes, from what was typed (Arabic digits and thousands commas included), or null. */
function amount(v: string): string | null {
  const s = westernDigits(v).replace(/[\s,٬]/g, '').replace('٫', '.');
  return /^\d{1,6}(\.\d{1,2})?$/.test(s) && Number(s) > 0 ? s : null;
}

/** Adds a plan (hidden, if it is a price agreed with one teacher), or changes one; hiding it later is its own button. */
export function PlanDialog({ plan, onClose, onSaved }: { plan: Plan | null; onClose: () => void; onSaved: (name: string) => void }) {
  const [name, setName] = useState(plan?.nameAr ?? '');
  const [tagline, setTagline] = useState(plan?.tagline ?? '');
  const [month, setMonth] = useState(plan ? typed(plan.priceMonthEgp) : '');
  const [year, setYear] = useState(plan ? typed(plan.priceYearEgp) : '');
  const [students, setStudents] = useState(plan?.maxStudents ? String(plan.maxStudents) : '');
  const [unlimited, setUnlimited] = useState(plan !== null && plan.maxStudents === null);
  const [assistants, setAssistants] = useState(plan ? String(plan.maxAssistants) : '');
  const [recommended, setRecommended] = useState(plan?.recommended ?? false);
  const [visible, setVisible] = useState(plan?.visible ?? true);
  // The year follows the month (at the plan's own ratio, ten months for a new one) until somebody types it.
  const [yearIsMine, setYearIsMine] = useState(false);
  const ratio = plan ? Number(plan.priceYearEgp) / Number(plan.priceMonthEgp) : 10;
  // Teachers who already use more than the new limits; null until the API says so.
  const [over, setOver] = useState<number | null>(null);

  const m = amount(month);
  const y = amount(year);
  const yearOk = m !== null && y !== null && Number(y) >= Number(m) && Number(y) <= Number(m) * 12;
  const maxStudents = unlimited ? null : intWithin(westernDigits(students), 1, 100_000);
  const maxAssistants = intWithin(westernDigits(assistants), 0, 1000);
  const ready = name.trim().length >= 2 && yearOk && (unlimited || maxStudents !== null) && maxAssistants !== null;
  const limit = (set: (v: string) => void) => (v: string) => {
    set(v);
    setOver(null);
  };

  return (
    <ActionDialog
      wide
      title={plan ? `تعديل باقة ${plan.nameAr}` : 'باقة جديدة'}
      confirm={over !== null ? 'احفظ برضه' : plan ? 'احفظ التعديل' : 'ضيف الباقة'}
      ready={ready}
      onClose={onClose}
      onConfirm={async (reason) => {
        const body = { nameAr: name.trim(), tagline: tagline.trim(), priceMonthEgp: m, priceYearEgp: y, maxStudents, maxAssistants, recommended, visible, reason, ...(over !== null ? { confirm: true } : {}) };
        try {
          await adminFetch(plan ? `/admin/plans/${plan.code}` : '/admin/plans', { method: plan ? 'PUT' : 'POST', body: JSON.stringify(body) });
        } catch (e) {
          if (!(e instanceof ApiError && e.code === 'plan_limits_in_use')) throw e;
          setOver(Number(e.details.teachers));
          return 'stay';
        }
        onSaved(body.nameAr);
      }}
    >
      <TextField label="اسم الباقة" value={name} onChange={setName} maxLength={30} />
      <TextField label="سطر تعريفي (بيظهر تحت الاسم على الموقع)" value={tagline} onChange={setTagline} maxLength={120} />
      <div className="grid gap-4 sm:grid-cols-2">
        <TextField
          label="سعر الشهر بالجنيه"
          inputMode="decimal"
          value={month}
          onChange={(v) => {
            setMonth(v);
            const next = amount(v);
            if (!yearIsMine && next !== null) setYear(String(Math.round(Number(next) * ratio)));
          }}
          error={month.trim() && m === null ? 'اكتب رقم، زي 399' : undefined}
        />
        <TextField
          label="سعر السنة بالجنيه"
          inputMode="decimal"
          value={year}
          onChange={(v) => {
            setYear(v);
            setYearIsMine(true);
          }}
          hint={(yearOk && yearlyGift(m, y)) || undefined}
          error={m !== null && year.trim() && !yearOk ? 'من سعر شهر واحد لسعر 12 شهر' : undefined}
        />
        <div>
          <TextField label="أقصى عدد طلاب" inputMode="numeric" value={unlimited ? '' : students} onChange={limit(setStudents)} disabled={unlimited} />
          <CheckField
            label="من غير حد"
            checked={unlimited}
            onChange={(v) => {
              setUnlimited(v);
              setOver(null);
            }}
          />
        </div>
        <TextField label="أقصى عدد مساعدين" inputMode="numeric" value={assistants} onChange={limit(setAssistants)} />
      </div>
      <div className="flex flex-col">
        <CheckField label="دي الباقة اللي بنرشّحها لأغلب المعلّمين" checked={recommended} onChange={setRecommended} />
        {!plan && <CheckField label="تظهر لكل المعلّمين أول ما تتحفظ" checked={visible} onChange={setVisible} />}
      </div>
      {plan ? (
        <p>السعر الجديد للاشتراكات الجديدة، وللمشتركين الحاليين من التجديد الجاي. الاسم والحدود بيتغيروا على طول لكل اللي على الباقة.</p>
      ) : (
        !visible && <p>هتتضاف مخفية: تقدر تسجّل بيها دفعة لمعلّم متفق معاه على سعر خاص، وتظهّرها للكل وقت ما تحب.</p>
      )}
      {over !== null && (
        <Alert>
          {over === 1
            ? 'فيه معلّم واحد عنده أكتر من الحد الجديد. اللي عنده هيفضل زي ما هو، بس مش هيقدر يضيف لحد ما يرقّي الباقة أو يقلّل.'
            : `فيه ${over === 2 ? 'معلّمين اتنين' : `${over.toLocaleString('en-US')} ${over <= 10 ? 'معلّمين' : 'معلّم'}`} عندهم أكتر من الحد الجديد. اللي عندهم هيفضل زي ما هو، بس مش هيقدروا يضيفوا لحد ما يرقّوا الباقة أو يقلّلوا.`}{' '}
          لو عايز المشتركين الحاليين يفضلوا على حدودهم، اخفي الباقة دي وضيف باقة جديدة بدالها.
        </Alert>
      )}
    </ActionDialog>
  );
}
