'use client';

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Button } from '@/components/ui/Button';
import { Card } from '@/components/ui/Card';
import { Dialog } from '@/components/ui/Dialog';
import { Pill } from '@/components/ui/Pill';
import { adminFetch } from '@/lib/admin-session';
import { ApiError } from '@/lib/api';
import { actionAr } from '../../audit-labels';
import { STATUS_LABEL, STATUS_TONE, dateAr, dateTimeAr, memberStatusAr, relativeAr, roleAr, type TenantStatus } from '../../format';
import { OwnerPhone, Reach, Steps, newcomerText, stepLabel, type Owner } from '../../reach';
import { REASON_MAX, REASON_MIN } from '../../ui';
import { PasswordLink } from './password-link';
import { TenantBilling } from './tenant-billing';

type Detail = {
  id: string;
  slug: string | null;
  displayName: string;
  status: TenantStatus;
  createdAt: string;
  honorific: string | null;
  ownerEmail: string | null;
  ownerPhone: string | null;
  contactedAt: string | null;
  steps: string[];
  reached: string[];
  staffCount: number;
  activeStudents: number;
  lastActivityAt: string | null;
  groupsActive: number;
  studentsTotal: number;
  familyDevices: number;
  pendingRegistrations: number;
  staff: { email: string; role: string; status: string }[];
};
type AuditItem = { id: string; createdAt: string; actorType: string; actorId: string | null; actorEmail?: string | null; action: string; entity: string | null; entityId: string | null; data: unknown };
type AuditPage = { items: AuditItem[]; nextBefore: string | null };

const ACTOR: Record<string, string> = { staff: 'مساعد/مدرس', family: 'ولي أمر', system: 'النظام', admin: 'الإدارة' };

function Stat({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex flex-col gap-1">
      <dt className="text-[13px] text-text-muted">{label}</dt>
      <dd className="text-[15px] font-semibold">{children}</dd>
    </div>
  );
}

function AuditRow({ item }: { item: AuditItem }) {
  const [open, setOpen] = useState(false);
  const label = actionAr(item.action);
  return (
    <li className="flex flex-col gap-2 border-b border-hairline py-3 last:border-0">
      <div className="flex flex-wrap items-center gap-x-4 gap-y-1 text-[14px]">
        {label ? (
          <span className="font-semibold">{label}</span>
        ) : (
          <span className="font-semibold" dir="ltr">
            {item.action}
          </span>
        )}
        {/* An admin is named; the shared API token has no name, so it stays «الإدارة». */}
        {item.actorEmail ? (
          <span className="text-text-muted" dir="ltr">
            {item.actorEmail}
          </span>
        ) : (
          <span className="text-text-muted">{ACTOR[item.actorType] ?? item.actorType}</span>
        )}
        <time dateTime={item.createdAt} className="text-text-muted">
          {dateTimeAr(item.createdAt)}
        </time>
      </div>
      {/* `data` can hold student names and money: collapsed by default. */}
      <button
        type="button"
        aria-expanded={open}
        onClick={() => setOpen(!open)}
        className="min-h-11 w-fit cursor-pointer bg-transparent p-0 text-[14px] text-text underline underline-offset-4"
      >
        {open ? 'إخفاء التفاصيل' : 'عرض التفاصيل'}
      </button>
      {open && (
        <pre dir="ltr" className="overflow-x-auto rounded-md bg-surface-raised p-3 text-[12px] leading-[1.6]">
          {JSON.stringify(item.data, null, 2)}
        </pre>
      )}
    </li>
  );
}

export function TenantDetail({ id }: { id: string }) {
  const [t, setT] = useState<Detail | null>(null);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [audit, setAudit] = useState<AuditItem[]>([]);
  const [next, setNext] = useState<string | null>(null);
  const [auditBusy, setAuditBusy] = useState(false);
  const [auditError, setAuditError] = useState(false);
  const [dialog, setDialog] = useState(false);
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const [formError, setFormError] = useState<string | null>(null);

  const loadAudit = useCallback(
    async (before: string | null) => {
      setAuditBusy(true);
      setAuditError(false);
      try {
        // The cursor is opaque: passed back exactly as the API gave it.
        const qs = before === null ? '' : `?before=${encodeURIComponent(before)}`;
        const r = await adminFetch<AuditPage>(`/admin/tenants/${id}/audit${qs}`);
        setAudit((a) => (before === null ? r.items : [...a, ...r.items]));
        setNext(r.nextBefore);
      } catch (e) {
        if (!(e instanceof ApiError && e.status === 401)) setAuditError(true);
      } finally {
        setAuditBusy(false);
      }
    },
    [id],
  );

  useEffect(() => {
    adminFetch<Detail>(`/admin/tenants/${id}`).then(setT, (e) => {
      if (e instanceof ApiError && e.status === 404) setLoadError('المدرس ده مش موجود');
      else if (!(e instanceof ApiError && e.status === 401)) setLoadError('مش قادرين نحمّل البيانات، جرّب تاني');
    });
    // eslint-disable-next-line react-hooks/set-state-in-effect -- initial audit page load
    void loadAudit(null);
  }, [id, loadAudit]);

  if (loadError) return <p role="alert" className="rounded-md bg-warn-soft px-4 py-3 text-warn">{loadError}</p>;
  if (!t) return <p className="text-text-muted">بنحمّل…</p>;

  const target: 'active' | 'suspended' = t.status === 'suspended' ? 'active' : 'suspended';
  const closeDialog = () => {
    setDialog(false);
    setReason('');
    setFormError(null);
  };
  const trimmed = reason.trim();
  const valid = trimmed.length >= REASON_MIN && trimmed.length <= REASON_MAX;
  const owner: Owner = { tenantId: id, name: t.displayName, honorific: t.honorific, phone: t.ownerPhone, email: t.ownerEmail };
  const nextStep = t.steps.find((s) => !t.reached.includes(s));

  async function submit() {
    if (!valid || !t) return;
    setBusy(true);
    setFormError(null);
    try {
      // Lifting a suspension does not always mean "active": the API answers with the status the subscription
      // puts the teacher back in (active, trial, or a fresh past-due grace period).
      const r = await adminFetch<{ status?: TenantStatus }>(`/admin/tenants/${id}/status`, { method: 'POST', body: JSON.stringify({ status: target, reason: trimmed }) });
      setT({ ...t, status: r.status ?? target });
      setDialog(false);
      setReason('');
      void loadAudit(null);
    } catch (e) {
      if (e instanceof ApiError && e.code === 'no_change') {
        setFormError('الحالة دي متسجّلة بالفعل');
        // Someone else changed it first: show what is stored now.
        adminFetch<Detail>(`/admin/tenants/${id}`).then(setT, () => {});
      } else if (e instanceof ApiError && e.status === 400) setFormError('السبب لازم يكون من 3 لـ 500 حرف');
      else if (!(e instanceof ApiError && e.status === 401)) setFormError('حصلت مشكلة، جرّب تاني');
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="flex flex-col gap-6">
      <Link href="/admin" className="w-fit text-[14px] text-text-muted underline underline-offset-4">
        رجوع للقائمة
      </Link>
      <Card className="flex flex-col gap-5">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex flex-wrap items-center gap-3">
            <h1 className="text-[24px] font-bold">{t.displayName}</h1>
            <Pill tone={STATUS_TONE[t.status]} data-testid="status-pill">
              {STATUS_LABEL[t.status]}
            </Pill>
          </div>
          <div className="flex flex-wrap gap-3">
            <PasswordLink id={id} phone={t.ownerPhone} onIssued={() => void loadAudit(null)} />
            {/* A cancelled subscription is already closed: there is nothing to suspend. */}
            {t.status !== 'cancelled' && (
              <Button
                kind={target === 'suspended' ? 'danger' : 'primary'}
                onClick={() => {
                  setFormError(null);
                  setDialog(true);
                }}
              >
                {target === 'suspended' ? 'إيقاف' : 'رفع الإيقاف'}
              </Button>
            )}
          </div>
        </div>
        <dl className="grid grid-cols-2 gap-4 md:grid-cols-4">
          <Stat label="الرابط"><span dir="ltr">{t.slug ?? '—'}</span></Stat>
          <Stat label="إيميل المالك"><span dir="ltr">{t.ownerEmail ?? '—'}</span></Stat>
          <Stat label="واتساب المالك"><OwnerPhone phone={t.ownerPhone} /></Stat>
          <Stat label="تاريخ التسجيل">{dateAr(t.createdAt)}</Stat>
          <Stat label="آخر نشاط">{relativeAr(t.lastActivityAt)}</Stat>
          <Stat label="طلاب نشطين">{t.activeStudents.toLocaleString('en-US')}</Stat>
          <Stat label="إجمالي الطلاب">{t.studentsTotal.toLocaleString('en-US')}</Stat>
          <Stat label="مجموعات نشطة">{t.groupsActive.toLocaleString('en-US')}</Stat>
          <Stat label="أجهزة أولياء الأمور">{t.familyDevices.toLocaleString('en-US')}</Stat>
          <Stat label="طلبات تسجيل معلّقة">{t.pendingRegistrations.toLocaleString('en-US')}</Stat>
          <Stat label="الفريق">{t.staffCount.toLocaleString('en-US')}</Stat>
        </dl>
        {nextStep && (
          <div className="flex flex-wrap items-center gap-x-6 gap-y-3 border-t border-hairline pt-4">
            <div className="flex flex-1 basis-56 flex-col gap-0.5">
              <Steps steps={t.steps} reached={t.reached} />
              <span className="text-[15px]">أول خطوات: ناقص {stepLabel(nextStep)}</span>
            </div>
            <div className="flex items-center gap-3">
              {t.contactedAt && <span className="text-[13px] text-text-muted">كلّمته {relativeAr(t.contactedAt)}</span>}
              <Reach
                owner={owner}
                text={newcomerText(owner, nextStep)}
                onSent={(contactedAt) => {
                  setT((cur) => cur && { ...cur, contactedAt });
                  void loadAudit(null);
                }}
              />
            </div>
          </div>
        )}
      </Card>

      <TenantBilling
        id={id}
        status={t.status}
        onChanged={(status) => {
          setT({ ...t, status });
          void loadAudit(null);
        }}
      />

      <Card className="flex flex-col gap-3">
        <h2 className="text-[20px] font-bold">الفريق</h2>
        <ul className="flex flex-col">
          {t.staff.map((s) => (
            <li key={s.email} className="flex flex-wrap items-center justify-between gap-2 border-b border-hairline py-2 text-[14px] last:border-0">
              <span dir="ltr">{s.email}</span>
              <span className="text-text-muted">
                {roleAr(s.role)}، {memberStatusAr(s.status)}
              </span>
            </li>
          ))}
        </ul>
      </Card>

      <Card className="flex flex-col gap-3">
        <h2 className="text-[20px] font-bold">سجل النشاط</h2>
        {audit.length === 0 && !auditBusy && !auditError && <p className="text-text-muted">مفيش نشاط لسه</p>}
        <ul>
          {audit.map((a) => (
            <AuditRow key={a.id} item={a} />
          ))}
        </ul>
        {auditError && (
          <p role="alert" className="rounded-md bg-warn-soft px-4 py-3 text-warn">
            مش قادرين نحمّل السجل، جرّب تاني
          </p>
        )}
        {next !== null && (
          <Button kind="ghost" loading={auditBusy} onClick={() => void loadAudit(next)}>
            تحميل المزيد
          </Button>
        )}
      </Card>

      <Dialog
        open={dialog}
        onClose={closeDialog}
        title={target === 'suspended' ? 'إيقاف المدرس' : 'رفع الإيقاف'}
        actions={
          <>
            <Button kind={target === 'suspended' ? 'danger' : 'primary'} loading={busy} disabled={!valid} onClick={() => void submit()}>
              {target === 'suspended' ? 'أوقف' : 'ارفع الإيقاف'}
            </Button>
            <Button kind="ghost" onClick={closeDialog}>
              إلغاء
            </Button>
          </>
        }
      >
        <div className="flex flex-col gap-3">
          {target === 'active' && <p>الحساب بيرجع لحالة اشتراكه: نشط لو لسه في مدة مدفوعة، أو تجريبي لو التجربة لسه شغالة، أو متأخر في الدفع.</p>}
          <label htmlFor="status-reason" className="text-[13px] font-semibold text-text">
            السبب (من 3 لـ 500 حرف)
          </label>
          <textarea
            id="status-reason"
            value={reason}
            maxLength={REASON_MAX}
            rows={3}
            onChange={(e) => setReason(e.target.value)}
            className="w-full rounded-md border border-hairline bg-surface p-3 text-[15px] text-text focus-visible:outline-2 focus-visible:outline-focus"
          />
          {formError && (
            <p role="alert" className="text-[13px] text-warn">
              {formError}
            </p>
          )}
        </div>
      </Dialog>
    </div>
  );
}
