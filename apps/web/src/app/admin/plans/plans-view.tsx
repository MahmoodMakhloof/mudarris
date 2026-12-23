'use client';

import { useCallback, useEffect, useState } from 'react';
import { Button } from '@/components/ui/Button';
import { Card } from '@/components/ui/Card';
import { KeyNumber } from '@/components/ui/KeyNumber';
import { Pill } from '@/components/ui/Pill';
import { adminFetch } from '@/lib/admin-session';
import { ApiError } from '@/lib/api';
import { assistantsLabel, egpNumber, studentsLabel, yearlyGift } from '@/lib/plan-labels';
import { dateTimeAr, egpAr } from '../format';
import { ActionDialog, Alert, NumberField, SelectField, intWithin } from '../ui';
import { TRIAL_MAX, TRIAL_MIN, changeAr, daysAr, teachersAr, type Change, type Plan, type Settings } from './plan';
import { PlanDialog } from './plan-dialog';

type Open = { kind: 'new' } | { kind: 'edit' | 'visibility'; plan: Plan } | { kind: 'prices' | 'trial' } | null;

function PlanCard({ p, onEdit, onVisibility }: { p: Plan; onEdit: () => void; onVisibility: () => void }) {
  const gift = yearlyGift(p.priceMonthEgp, p.priceYearEgp);
  return (
    <Card as="article" aria-label={`باقة ${p.nameAr}`} className="flex flex-col gap-4 p-5">
      <div className="flex flex-col gap-1">
        <div className="flex flex-wrap items-center gap-2">
          <h3 className="text-[18px] font-bold">{p.nameAr}</h3>
          {p.visible && p.recommended && <Pill tone="soft">المرشّحة</Pill>}
          {!p.visible && <Pill>مخفية</Pill>}
        </div>
        {p.tagline && <p className="text-[14px] leading-[1.7] text-text-muted">{p.tagline}</p>}
      </div>
      <div>
        <p className="flex items-baseline gap-1.5">
          <KeyNumber value={egpNumber(p.priceMonthEgp)} className="text-[32px] leading-[1.2]" />
          <span className="text-[14px] text-text-muted">ج في الشهر</span>
        </p>
        <p className="text-[14px] text-text-muted">
          {egpAr(p.priceYearEgp)} في السنة{gift && `، ${gift}`}
        </p>
      </div>
      <p className="text-[15px] leading-[1.8]">
        {studentsLabel(p.maxStudents)}
        <br />
        {assistantsLabel(p.maxAssistants)}
      </p>
      <div className="mt-auto flex flex-col gap-3 border-t border-hairline pt-4">
        <p className="text-[14px] text-text-muted">{teachersAr(p.teachers)}</p>
        <div className="flex gap-2">
          <Button kind="secondary" onClick={onEdit} aria-label={`تعديل باقة ${p.nameAr}`}>
            تعديل
          </Button>
          <Button kind="ghost" onClick={onVisibility} aria-label={`${p.visible ? 'إخفاء' : 'إظهار'} باقة ${p.nameAr}`}>
            {p.visible ? 'إخفاء' : 'إظهار'}
          </Button>
        </div>
      </div>
    </Card>
  );
}

function VisibilityDialog({ plan, isTrialPlan, onClose, onSaved }: { plan: Plan; isTrialPlan: boolean; onClose: () => void; onSaved: (say: string) => void }) {
  const hide = plan.visible;
  const onIt = plan.teachers.paying + plan.teachers.trial + plan.teachers.suspended;
  return (
    <ActionDialog
      title={`${hide ? 'إخفاء' : 'إظهار'} باقة ${plan.nameAr}`}
      confirm={hide ? 'إخفاء' : 'إظهار'}
      onClose={onClose}
      onConfirm={async (reason) => {
        const { nameAr, tagline, priceMonthEgp, priceYearEgp, maxStudents, maxAssistants, recommended } = plan;
        await adminFetch(`/admin/plans/${plan.code}`, { method: 'PUT', body: JSON.stringify({ nameAr, tagline, priceMonthEgp, priceYearEgp, maxStudents, maxAssistants, recommended, visible: !hide, reason }) });
        onSaved(hide ? `باقة ${nameAr} اتخفت` : `باقة ${nameAr} ظهرت للمعلّمين`);
      }}
    >
      {hide ? (
        <>
          <p>محدش جديد هيقدر يختارها. {onIt > 0 && `اللي عليها (${teachersAr(plan.teachers)}) هيفضلوا عليها، واللي دفع فيها يجدّد بسعرها.`}</p>
          {isTrialPlan && <p>التجربة المجانية ماشية بحدود الباقة دي وهتفضل كده. لو عايزها بحدود باقة تانية، غيّرها من «التجربة المجانية».</p>}
        </>
      ) : (
        <p>هترجع تظهر لكل المعلّمين بسعر {egpAr(plan.priceMonthEgp)} في الشهر.</p>
      )}
    </ActionDialog>
  );
}

/** The prices go in front of everyone: the dialog repeats them, so a slipped digit is seen before it is public. */
function PricesDialog({ plans, settings, onClose, onSaved }: { plans: Plan[]; settings: Settings; onClose: () => void; onSaved: (say: string) => void }) {
  const show = !settings.pricesPublic;
  return (
    <ActionDialog
      title={show ? 'عرض الأسعار على الموقع' : 'إخفاء الأسعار من الموقع'}
      confirm={show ? 'اعرض الأسعار' : 'اخفي الأسعار'}
      onClose={onClose}
      onConfirm={async (reason) => {
        await adminFetch('/admin/billing/settings', { method: 'PUT', body: JSON.stringify({ ...settings, pricesPublic: show, reason }) });
        onSaved(show ? 'الأسعار ظهرت على الموقع' : 'الأسعار اتخفت من الموقع');
      }}
    >
      {show ? (
        <>
          <p>أي حد يفتح صفحة الأسعار هيشوف:</p>
          <ul className="flex flex-col gap-1 text-text">
            {plans.map((p) => (
              <li key={p.code}>
                <b>{p.nameAr}</b>: {egpAr(p.priceMonthEgp)} في الشهر، {egpAr(p.priceYearEgp)} في السنة
              </li>
            ))}
          </ul>
        </>
      ) : (
        <p>صفحة الأسعار هترجع تقول إن الأسعار هتتعلن قريب. المعلّمين هيفضلوا يشوفوا الباقات في التطبيق.</p>
      )}
    </ActionDialog>
  );
}

function TrialDialog({ plans, settings, onClose, onSaved }: { plans: Plan[]; settings: Settings; onClose: () => void; onSaved: (say: string) => void }) {
  const [days, setDays] = useState(String(settings.trialDays));
  const [code, setCode] = useState(settings.trialPlanCode);
  const n = intWithin(days, TRIAL_MIN, TRIAL_MAX);
  return (
    <ActionDialog
      title="التجربة المجانية"
      confirm="احفظ التعديل"
      ready={n !== null}
      onClose={onClose}
      onConfirm={async (reason) => {
        await adminFetch('/admin/billing/settings', { method: 'PUT', body: JSON.stringify({ ...settings, trialDays: n, trialPlanCode: code, reason }) });
        onSaved('التجربة المجانية اتعدّلت');
      }}
    >
      <NumberField label={`عدد الأيام (من ${TRIAL_MIN} لـ ${TRIAL_MAX})`} value={days} onChange={setDays} min={TRIAL_MIN} max={TRIAL_MAX} />
      <SelectField label="بحدود باقة" value={code} onChange={(e) => setCode(e.target.value)}>
        {plans.map((p) => (
          <option key={p.code} value={p.code}>
            {p.nameAr}
            {!p.visible && ' (مخفية)'}
          </option>
        ))}
      </SelectField>
      <p>للي هيسجّلوا من دلوقتي. اللي في التجربة بالفعل، مدتهم وحدودهم زي ما هي.</p>
    </ActionDialog>
  );
}

/** One row of «الموقع والتجربة»: what it is now, and the button that changes it. */
function SettingRow({ title, pill, children, action, onClick }: { title: string; pill?: React.ReactNode; children: React.ReactNode; action: string; onClick: () => void }) {
  return (
    <div className="flex flex-wrap items-center justify-between gap-x-6 gap-y-3 py-4 first:pt-0 last:pb-0">
      <div className="max-w-[62ch] flex-1 basis-72">
        <p className="flex flex-wrap items-center gap-2 font-semibold">
          {title}
          {pill}
        </p>
        <p className="text-[14px] leading-[1.7] text-text-muted">{children}</p>
      </div>
      <Button kind="ghost" onClick={onClick}>
        {action}
      </Button>
    </div>
  );
}

export function PlansView() {
  const [plans, setPlans] = useState<Plan[] | null>(null);
  const [history, setHistory] = useState<Change[]>([]);
  const [settings, setSettings] = useState<Settings | null>(null);
  const [failed, setFailed] = useState(false);
  const [open, setOpen] = useState<Open>(null);
  const [saved, setSaved] = useState<string | null>(null);

  const load = useCallback(() => {
    const fail = (e: unknown) => {
      if (!(e instanceof ApiError && e.status === 401)) setFailed(true);
    };
    adminFetch<{ plans: Plan[]; history: Change[] }>('/admin/plans').then((r) => {
      setPlans(r.plans);
      setHistory(r.history);
      setFailed(false);
    }, fail);
    adminFetch<Settings & { paymentsOpen: boolean }>('/admin/billing/settings').then(({ trialDays, trialPlanCode, pricesPublic }) => setSettings({ trialDays, trialPlanCode, pricesPublic }), fail);
  }, []);
  useEffect(load, [load]);

  const close = () => setOpen(null);
  const done = (say: string) => {
    setSaved(say);
    load();
    // The pricing page is kept for 5 minutes; if this does not go through, it catches up by itself.
    adminFetch('/web-api/revalidate/pricing', { method: 'POST' }).catch(() => undefined);
  };
  const visible = plans?.filter((p) => p.visible) ?? [];
  const hidden = plans?.filter((p) => !p.visible) ?? [];
  const trialPlan = plans?.find((p) => p.code === settings?.trialPlanCode);
  const card = (p: Plan) => <PlanCard key={p.code} p={p} onEdit={() => setOpen({ kind: 'edit', plan: p })} onVisibility={() => setOpen({ kind: 'visibility', plan: p })} />;

  return (
    <div className="flex flex-col gap-10">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h1 className="text-[24px] font-bold">الباقات</h1>
          <p className="text-[14px] text-text-muted">اللي بتحطه هنا هو اللي بيظهر في التطبيق وعلى الموقع، وبيتحاسب بيه كل اشتراك.</p>
        </div>
        <Button onClick={() => setOpen({ kind: 'new' })}>باقة جديدة</Button>
      </div>
      {failed && <Alert>جزء من البيانات محمّلش، حدّث الصفحة</Alert>}
      <p role="status" className={saved ? 'rounded-md bg-ok-soft px-4 py-3 text-ok' : 'sr-only'}>
        {saved}
      </p>

      <section className="grid gap-4 md:grid-cols-2 lg:grid-cols-3">
        <h2 className="sr-only">باقات ظاهرة</h2>
        {plans === null && !failed && <p className="text-text-muted">بنحمّل الباقات…</p>}
        {visible.map(card)}
      </section>

      {hidden.length > 0 && (
        <section className="flex flex-col gap-4">
          <div>
            <h2 className="text-[20px] font-bold">باقات مخفية</h2>
            <p className="text-[14px] text-text-muted">محدش جديد بيشوفها، واللي عليها بيكمّل ويجدّد بسعرها.</p>
          </div>
          <div className="grid gap-4 md:grid-cols-2 lg:grid-cols-3">{hidden.map(card)}</div>
        </section>
      )}

      {settings && plans && (
        <section className="flex flex-col gap-4">
          <h2 className="text-[20px] font-bold">الموقع والتجربة</h2>
          <Card className="flex flex-col divide-y divide-hairline p-5">
            <SettingRow
              title="الأسعار على الموقع"
              pill={settings.pricesPublic ? <Pill tone="ok">ظاهرة</Pill> : <Pill>مش ظاهرة</Pill>}
              action={settings.pricesPublic ? 'اخفي الأسعار' : 'اعرض الأسعار'}
              onClick={() => setOpen({ kind: 'prices' })}
            >
              {settings.pricesPublic ? 'صفحة الأسعار بتعرض الباقات الظاهرة بأسعارها.' : 'صفحة الأسعار بتقول إن الأسعار هتتعلن قريب. المعلّمين بيشوفوا الباقات في التطبيق في كل الأحوال.'}
            </SettingRow>
            <SettingRow title="التجربة المجانية" action="عدّل التجربة" onClick={() => setOpen({ kind: 'trial' })}>
              {daysAr(settings.trialDays)}
              {trialPlan && ` بحدود باقة «${trialPlan.nameAr}» (${studentsLabel(trialPlan.maxStudents)}، ${assistantsLabel(trialPlan.maxAssistants)})`}.
            </SettingRow>
          </Card>
        </section>
      )}

      {history.length > 0 && (
        <section className="flex flex-col gap-4">
          <h2 className="text-[20px] font-bold">آخر التغييرات</h2>
          <Card className="p-5">
            <ol className="flex flex-col divide-y divide-hairline">
              {history.map((c, i) => {
                const { title, lines } = changeAr(c);
                return (
                  <li key={`${c.at}-${i}`} className="flex flex-col gap-1 py-3 text-[15px] leading-[1.7] first:pt-0 last:pb-0">
                    <p>
                      <b>{title}</b>: {lines.join('، ')}
                    </p>
                    <p className="text-[13px] text-text-muted">
                      «{c.reason}»، {c.by ? <bdi>{c.by}</bdi> : 'من سكربت'}، {dateTimeAr(c.at)}
                    </p>
                  </li>
                );
              })}
            </ol>
          </Card>
        </section>
      )}

      {open?.kind === 'new' && <PlanDialog plan={null} onClose={close} onSaved={(name) => done(`باقة ${name} اتضافت`)} />}
      {open?.kind === 'edit' && <PlanDialog plan={open.plan} onClose={close} onSaved={(name) => done(`باقة ${name} اتعدّلت`)} />}
      {open?.kind === 'visibility' && <VisibilityDialog plan={open.plan} isTrialPlan={open.plan.code === settings?.trialPlanCode} onClose={close} onSaved={done} />}
      {open?.kind === 'prices' && settings && <PricesDialog plans={visible} settings={settings} onClose={close} onSaved={done} />}
      {open?.kind === 'trial' && settings && plans && <TrialDialog plans={plans} settings={settings} onClose={close} onSaved={done} />}
    </div>
  );
}
