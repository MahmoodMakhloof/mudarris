'use client';

import { useCallback, useEffect, useState } from 'react';
import { Button } from '@/components/ui/Button';
import { Card } from '@/components/ui/Card';
import { Pill } from '@/components/ui/Pill';
import { adminFetch } from '@/lib/admin-session';
import { ApiError } from '@/lib/api';
import { PAYMENT_STATUS_LABEL, PAYMENT_STATUS_TONE, dateAr, egpAr, intervalAr, lastDayAr, methodAr, paymentKindAr, relativeAr, type PaymentStatus, type TenantStatus } from '../../format';
import type { Plan } from '../../plans/plan';
import { ActionDialog, Alert, NumberField, SelectField, Table, cellCls, intWithin, rowCls } from '../../ui';

type Billing = {
  subscription: {
    planCode: string;
    planName: string;
    limits: { maxStudents: number | null; maxAssistants: number };
    interval: string;
    priceEgp: string;
    status: TenantStatus;
    trialEndsAt: string | null;
    currentPeriodEnd: string | null;
    creditMonths: number;
    paymentMethod: string | null;
  } | null;
  usage: { students: number; assistants: number };
  payments: { id: string; kind: string; planName: string; interval: string; amountEgp: string; status: PaymentStatus; method: string | null; createdAt: string; paidAt: string | null }[];
};
type Action = 'pay' | 'trial' | 'months';

/** Methods an admin can record: money that reached the owner outside the gateway. */
const METHODS = ['cash', 'bank_transfer', 'instapay', 'wallet'] as const;

function Fact({ label, children, note }: { label: string; children: React.ReactNode; note?: string }) {
  return (
    <div className="flex flex-col gap-1">
      <dt className="text-[13px] text-text-muted">{label}</dt>
      <dd className="text-[15px] font-semibold">
        {children}
        {note && <span className="block text-[13px] font-normal text-text-muted">{note}</span>}
      </dd>
    </div>
  );
}

function RecordPayment({ id, current, onClose, onDone }: { id: string; current: { planCode: string; interval: string }; onClose: () => void; onDone: (status: TenantStatus) => void }) {
  const [plan, setPlan] = useState(current.planCode);
  const [interval, setInterval] = useState(current.interval);
  const [method, setMethod] = useState<string>('cash');
  // One id per opened form: if the answer is lost and the admin presses again, the API records one payment, not two.
  const [paymentId] = useState(() => crypto.randomUUID());
  const [plans, setPlans] = useState<Plan[] | null>(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    adminFetch<{ plans: Plan[] }>('/admin/plans').then(
      (r) => setPlans(r.plans),
      () => setFailed(true),
    );
  }, []);
  const chosen = plans?.find((p) => p.code === plan);
  const price = interval === 'year' ? chosen?.priceYearEgp : chosen?.priceMonthEgp;
  return (
    <ActionDialog
      title="تسجيل دفعة اشتراك"
      confirm="سجّل الدفعة"
      ready={chosen !== undefined}
      onClose={onClose}
      onConfirm={async (reason) => {
        const r = await adminFetch<{ status: TenantStatus }>(`/admin/tenants/${id}/record-payment`, { method: 'POST', body: JSON.stringify({ paymentId, planCode: plan, interval, method, reason }) });
        onDone(r.status);
      }}
    >
      <p>لفلوس وصلتك برّه الموقع. الاشتراك بيتفعّل أو بيتمدّ على طول، ومفيش إلغاء بعد التسجيل.</p>
      <SelectField label="الباقة" value={plan} onChange={(e) => setPlan(e.target.value)}>
        {/* Hidden plans too: that is how a price agreed with one teacher is recorded. */}
        {plans?.map((p) => (
          <option key={p.code} value={p.code}>
            {p.visible ? p.nameAr : `${p.nameAr} (مخفية، ${egpAr(p.priceMonthEgp)})`}
          </option>
        ))}
      </SelectField>
      <SelectField label="المدة" value={interval} onChange={(e) => setInterval(e.target.value)}>
        <option value="month">شهر</option>
        <option value="year">سنة</option>
      </SelectField>
      <SelectField label="طريقة الدفع" value={method} onChange={(e) => setMethod(e.target.value)}>
        {METHODS.map((m) => (
          <option key={m} value={m}>
            {methodAr(m)}
          </option>
        ))}
      </SelectField>
      <p className="font-semibold text-text">المبلغ اللي هيتسجل: {egpAr(price)}</p>
      {failed && <Alert>مش قادرين نحمّل الباقات. اقفل الشاشة وجرّب تاني.</Alert>}
    </ActionDialog>
  );
}

function ExtendTrial({ id, onClose, onDone }: { id: string; onClose: () => void; onDone: (status: TenantStatus) => void }) {
  const [days, setDays] = useState('14');
  const n = intWithin(days, 1, 90);
  return (
    <ActionDialog
      title="مدّ التجربة"
      confirm="مدّ التجربة"
      ready={n !== null}
      onClose={onClose}
      onConfirm={async (reason) => {
        const r = await adminFetch<{ status: TenantStatus }>(`/admin/tenants/${id}/extend-trial`, { method: 'POST', body: JSON.stringify({ days: n, reason }) });
        onDone(r.status);
      }}
    >
      <NumberField label="عدد الأيام (من 1 لـ 90)" value={days} onChange={setDays} min={1} max={90} />
    </ActionDialog>
  );
}

function GrantMonths({ id, active, onClose, onDone }: { id: string; active: boolean; onClose: () => void; onDone: (status: TenantStatus) => void }) {
  const [months, setMonths] = useState('1');
  const n = intWithin(months, 1, 24);
  return (
    <ActionDialog
      title="شهور هدية"
      confirm="ضيف الشهور"
      ready={n !== null}
      onClose={onClose}
      onConfirm={async (reason) => {
        const r = await adminFetch<{ status: TenantStatus }>(`/admin/tenants/${id}/grant-months`, { method: 'POST', body: JSON.stringify({ months: n, reason }) });
        onDone(r.status);
      }}
    >
      <p>{active ? 'الشهور بتتضاف على آخر المدة المدفوعة.' : 'الحساب مش مشترك دلوقتي، فالشهور هتتحفظ له وتتضاف مع أول دفعة.'}</p>
      <NumberField label="عدد الشهور (من 1 لـ 24)" value={months} onChange={setMonths} min={1} max={24} />
    </ActionDialog>
  );
}

/** The teacher's subscription: what they are on, what they paid, and the three things an admin does about it. */
export function TenantBilling({ id, status, onChanged }: { id: string; status: TenantStatus; onChanged: (status: TenantStatus) => void }) {
  const [b, setB] = useState<Billing | null>(null);
  const [failed, setFailed] = useState(false);
  const [action, setAction] = useState<Action | null>(null);

  const load = useCallback(() => {
    adminFetch<Billing>(`/admin/billing/tenants/${id}`).then(
      (r) => {
        setB(r);
        setFailed(false);
      },
      (e) => {
        if (!(e instanceof ApiError && e.status === 401)) setFailed(true);
      },
    );
  }, [id]);
  // `status` is a dependency on purpose: suspending or lifting a suspension above changes the subscription too.
  useEffect(load, [load, status]);

  const done = (next: TenantStatus) => {
    load();
    onChanged(next);
  };
  const s = b?.subscription;
  // Only a trial, or a suspended account that never paid, has a trial to extend (SubscriptionService.extendTrial).
  const canExtend = s?.status === 'trial' || (s?.status === 'suspended' && !s.currentPeriodEnd);
  const end = s?.currentPeriodEnd ?? s?.trialEndsAt ?? null;

  return (
    <Card as="section" aria-label="الاشتراك" className="flex flex-col gap-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <h2 className="text-[20px] font-bold">الاشتراك</h2>
        {s && (
          <div className="flex flex-wrap gap-2">
            {s.status !== 'cancelled' && <Button onClick={() => setAction('pay')}>تسجيل دفعة</Button>}
            {canExtend && (
              <Button kind="ghost" onClick={() => setAction('trial')}>
                مدّ التجربة
              </Button>
            )}
            {s.status !== 'cancelled' && (
              <Button kind="ghost" onClick={() => setAction('months')}>
                شهور هدية
              </Button>
            )}
          </div>
        )}
      </div>
      {failed && <Alert>مش قادرين نحمّل الاشتراك، جرّب تاني</Alert>}
      {b && !s && <p className="text-text-muted">المدرس ده ملوش اشتراك متسجل.</p>}
      {s && b && (
        <>
          <dl className="grid grid-cols-2 gap-4 md:grid-cols-4">
            <Fact label="الباقة" note={s.status === 'active' ? `${intervalAr(s.interval)}، ${egpAr(s.priceEgp)}` : undefined}>
              {s.planName}
            </Fact>
            <Fact label={s.currentPeriodEnd ? 'المدة المدفوعة لحد' : 'التجربة لحد'} note={end ? relativeAr(end) : undefined}>
              {lastDayAr(end)}
            </Fact>
            <Fact label="الطلاب من حد الباقة">
              {b.usage.students.toLocaleString('en-US')} من {s.limits.maxStudents?.toLocaleString('en-US') ?? 'غير محدود'}
            </Fact>
            <Fact label="المساعدين من حد الباقة">
              {b.usage.assistants.toLocaleString('en-US')} من {s.limits.maxAssistants}
            </Fact>
            {s.creditMonths > 0 && <Fact label="شهور هدية محفوظة">{s.creditMonths}</Fact>}
          </dl>
          <div className="flex flex-col gap-2">
            <h3 className="text-[15px] font-semibold">مدفوعات الاشتراك</h3>
            <Table head={['التاريخ', 'المبلغ', 'الباقة', 'النوع', 'الطريقة', 'الحالة']} minWidth="min-w-[620px]" empty={b.payments.length === 0}>
              {b.payments.map((p) => (
                <tr key={p.id} className={rowCls}>
                  <td className={cellCls}>{dateAr(p.paidAt ?? p.createdAt)}</td>
                  <td className={cellCls}>{egpAr(p.amountEgp)}</td>
                  <td className={cellCls}>
                    {p.planName}، {intervalAr(p.interval)}
                  </td>
                  <td className={cellCls}>{paymentKindAr(p.kind)}</td>
                  <td className={cellCls}>{methodAr(p.method)}</td>
                  <td className={cellCls}>
                    <Pill tone={PAYMENT_STATUS_TONE[p.status]}>{PAYMENT_STATUS_LABEL[p.status]}</Pill>
                  </td>
                </tr>
              ))}
            </Table>
          </div>
        </>
      )}
      {s && action === 'pay' && <RecordPayment id={id} current={s} onClose={() => setAction(null)} onDone={done} />}
      {s && action === 'trial' && <ExtendTrial id={id} onClose={() => setAction(null)} onDone={done} />}
      {s && action === 'months' && <GrantMonths id={id} active={s.status === 'active' && !!s.currentPeriodEnd} onClose={() => setAction(null)} onDone={done} />}
    </Card>
  );
}
