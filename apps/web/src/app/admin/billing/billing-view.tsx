'use client';

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Button } from '@/components/ui/Button';
import { Card } from '@/components/ui/Card';
import { KeyNumber } from '@/components/ui/KeyNumber';
import { Pill } from '@/components/ui/Pill';
import { adminFetch } from '@/lib/admin-session';
import { ApiError } from '@/lib/api';
import { PAYMENT_STATUS_LABEL, PAYMENT_STATUS_TONE, STATUS_LABEL, STATUS_TONE, dateAr, egpAr, intervalAr, methodAr, piastersAr, relativeAr, type PaymentStatus, type TenantStatus } from '../format';
import { Reach, dueText, type Owner } from '../reach';
import { ActionDialog, Alert, SelectField, Table, cellCls, linkCls, rowButtonCls, rowCls } from '../ui';

type Mrr = { mrrPiasters: string; activeSubscriptions: number; newMrr: string; churnedMrr: string };
type Funnel = { signups: number; milestones: { key: string; count: number }[]; paid: number };
type Due = {
  tenantId: string;
  tenantName: string;
  status: TenantStatus;
  planName: string;
  interval: string;
  priceEgp: string;
  endsAt: string;
  honorific: string | null;
  ownerEmail: string | null;
  ownerPhone: string | null;
  contactedAt: string | null;
};
type Payment = { id: string; tenantId: string; tenantName: string; planName: string; interval: string; amountEgp: string; status: PaymentStatus; method: string | null; createdAt: string; paidAt: string | null };
type Reconcile = { outcome: 'noop' | 'applied' | 'unknown'; paymentStatus: PaymentStatus };

const STATUSES: PaymentStatus[] = ['pending', 'success', 'failed', 'refunded'];
const PAYMENTS_STEP = 100;
const PAYMENTS_MAX = 500;
/** In the order a new teacher goes through them. */
const MILESTONE: Record<string, string> = {
  group_created: 'عملوا مجموعة',
  students_added: 'ضافوا طلاب',
  attendance_taken: 'سجّلوا حضور',
  invoices_issued: 'طلّعوا فواتير',
  family_code_shared: 'بعتوا كود لولي أمر',
  family_code_redeemed: 'ولي أمر دخل بالكود',
};

function Tile({ label, value }: { label: string; value: string | number | undefined }) {
  return (
    <Card className="flex flex-col gap-1">
      <span className="text-[13px] text-text-muted">{label}</span>
      {value === undefined ? <span className="text-[28px] leading-[1.3] text-text-muted">—</span> : <KeyNumber value={value} className="text-[28px] leading-[1.3]" />}
    </Card>
  );
}

function DueRow({ d, onSent }: { d: Due; onSent: (contactedAt: string) => void }) {
  const owner: Owner = { tenantId: d.tenantId, name: d.tenantName, honorific: d.honorific, phone: d.ownerPhone, email: d.ownerEmail };
  return (
    <tr className={rowCls}>
      <td className={cellCls}>
        <Link href={`/admin/tenants/${d.tenantId}`} className={linkCls}>
          {d.tenantName}
        </Link>
      </td>
      <td className={cellCls}>
        {relativeAr(d.endsAt)}
        <span className="block text-[13px] text-text-muted">{dateAr(d.endsAt)}</span>
      </td>
      <td className={cellCls}>
        <Pill tone={STATUS_TONE[d.status]}>{STATUS_LABEL[d.status]}</Pill>
      </td>
      <td className={cellCls}>
        {d.planName}
        {d.status !== 'trial' && `، ${egpAr(d.priceEgp)}`}
      </td>
      <td className={cellCls}>
        <div className="flex flex-wrap items-center gap-3">
          <Reach owner={owner} text={dueText(owner, d.status, d.endsAt)} onSent={onSent} />
          {d.contactedAt && <span className="text-[13px] text-text-muted">كلّمته {relativeAr(d.contactedAt)}</span>}
        </div>
      </td>
    </tr>
  );
}

/** Asks the gateway first; only when it knows nothing does the admin decide from what they checked themselves. */
function ReviewPayment({ p, onClose, onDone }: { p: Payment; onClose: () => void; onDone: () => void }) {
  const [unknown, setUnknown] = useState(false);
  const [resolution, setResolution] = useState<'success' | 'failed'>('success');
  return (
    <ActionDialog
      title="مراجعة دفعة معلّقة"
      confirm={unknown ? 'سجّل النتيجة' : 'اسأل بوابة الدفع'}
      onClose={onClose}
      onConfirm={async (reason) => {
        const r = await adminFetch<Reconcile>(`/admin/billing/payments/${p.id}/reconcile`, { method: 'POST', body: JSON.stringify(unknown ? { resolution, reason } : { reason }) });
        if (r.outcome === 'unknown') {
          setUnknown(true);
          return 'stay';
        }
        onDone();
      }}
    >
      <p>
        {p.tenantName}، {egpAr(p.amountEgp)}، {dateAr(p.createdAt)}
      </p>
      {unknown && (
        <>
          <p className="font-semibold text-text">بوابة الدفع معندهاش نتيجة للدفعة دي. راجع حسابك الأول، وبعدين سجّل اللي حصل.</p>
          <SelectField label="النتيجة" value={resolution} onChange={(e) => setResolution(e.target.value as 'success' | 'failed')}>
            <option value="success">الفلوس وصلت: فعّل الاشتراك</option>
            <option value="failed">الفلوس موصلتش</option>
          </SelectField>
        </>
      )}
    </ActionDialog>
  );
}

export function BillingView() {
  const [open, setOpen] = useState<boolean | null>(null);
  const [mrr, setMrr] = useState<Mrr | null>(null);
  const [funnel, setFunnel] = useState<Funnel | null>(null);
  const [due, setDue] = useState<Due[] | null>(null);
  const [payments, setPayments] = useState<Payment[] | null>(null);
  const [status, setStatus] = useState('');
  const [limit, setLimit] = useState(PAYMENTS_STEP);
  const [review, setReview] = useState<Payment | null>(null);
  const [failed, setFailed] = useState(false);

  const fail = useCallback((e: unknown) => {
    if (!(e instanceof ApiError && e.status === 401)) setFailed(true);
  }, []);
  const loadSummary = useCallback(() => {
    adminFetch<Mrr>('/admin/metrics/mrr').then(setMrr, fail);
    adminFetch<Funnel>('/admin/metrics/funnel').then(setFunnel, fail);
    adminFetch<{ due: Due[] }>('/admin/billing/due').then((r) => setDue(r.due), fail);
  }, [fail]);
  const loadPayments = useCallback(() => {
    let live = true;
    const q = new URLSearchParams({ limit: String(limit) });
    if (status) q.set('status', status);
    adminFetch<{ payments: Payment[] }>(`/admin/billing/payments?${q}`).then((r) => live && setPayments(r.payments), fail);
    return () => {
      live = false;
    };
  }, [fail, limit, status]);

  useEffect(() => {
    adminFetch<{ paymentsOpen: boolean }>('/admin/billing/settings').then((r) => setOpen(r.paymentsOpen), fail);
    loadSummary();
  }, [fail, loadSummary]);
  useEffect(loadPayments, [loadPayments]);

  return (
    <div className="flex flex-col gap-8">
      <h1 className="text-[24px] font-bold">الاشتراكات والمدفوعات</h1>
      {failed && <Alert>جزء من البيانات محمّلش، حدّث الصفحة</Alert>}
      {open === false && (
        <Card as="section" aria-label="حالة الدفع" className="flex flex-col gap-1">
          <p className="font-semibold">الدفع الأونلاين لسه مقفول</p>
          <p className="text-[15px] leading-[1.7] text-text-muted">مفيش تجربة ولا اشتراك بيقف لوحده دلوقتي. اللي يدفعلك كاش أو تحويل، افتح صفحته واضغط «تسجيل دفعة».</p>
        </Card>
      )}

      <section aria-label="الإيراد" className="grid grid-cols-2 gap-4 md:grid-cols-4">
        <Tile label="الإيراد الشهري" value={mrr ? piastersAr(mrr.mrrPiasters) : undefined} />
        <Tile label="اشتراكات مدفوعة" value={mrr?.activeSubscriptions} />
        <Tile label="إيراد زاد آخر 30 يوم" value={mrr ? piastersAr(mrr.newMrr) : undefined} />
        <Tile label="إيراد راح آخر 30 يوم" value={mrr ? piastersAr(mrr.churnedMrr) : undefined} />
      </section>

      <section className="flex flex-col gap-4">
        <div>
          <h2 className="text-[20px] font-bold">محتاجين متابعة</h2>
          <p className="text-[14px] text-text-muted">تجربة أو اشتراك خلص، أو هيخلص خلال أسبوع.</p>
        </div>
        <Table head={['المدرس', 'بيخلص', 'الحالة', 'الباقة', 'كلّمه']} minWidth="min-w-[640px]" empty={due?.length === 0}>
          {due?.map((d) => (
            <DueRow
              key={d.tenantId}
              d={d}
              onSent={(contactedAt) => setDue((cur) => cur && cur.map((x) => (x.tenantId === d.tenantId ? { ...x, contactedAt } : x)))}
            />
          ))}
        </Table>
      </section>

      <section className="flex flex-col gap-4">
        <div className="flex flex-wrap items-end justify-between gap-3">
          <h2 className="text-[20px] font-bold">المدفوعات</h2>
          <div className="min-w-44">
            <SelectField
              label="حالة الدفعة"
              value={status}
              onChange={(e) => {
                setStatus(e.target.value);
                setLimit(PAYMENTS_STEP);
              }}
            >
              <option value="">الكل</option>
              {STATUSES.map((s) => (
                <option key={s} value={s}>
                  {PAYMENT_STATUS_LABEL[s]}
                </option>
              ))}
            </SelectField>
          </div>
        </div>
        <Table head={['المدرس', 'المبلغ', 'الحالة', 'الباقة', 'الطريقة', 'التاريخ']} minWidth="min-w-[720px]" empty={payments?.length === 0}>
          {payments?.map((p) => (
            <tr key={p.id} className={rowCls}>
              <td className={cellCls}>
                <Link href={`/admin/tenants/${p.tenantId}`} className={linkCls}>
                  {p.tenantName}
                </Link>
              </td>
              <td className={cellCls}>{egpAr(p.amountEgp)}</td>
              <td className={cellCls}>
                <div className="flex flex-wrap items-center gap-2">
                  <Pill tone={PAYMENT_STATUS_TONE[p.status]}>{PAYMENT_STATUS_LABEL[p.status]}</Pill>
                  {p.status === 'pending' && (
                    <button type="button" onClick={() => setReview(p)} className={rowButtonCls}>
                      راجع
                    </button>
                  )}
                </div>
              </td>
              <td className={cellCls}>
                {p.planName}، {intervalAr(p.interval)}
              </td>
              <td className={cellCls}>{methodAr(p.method)}</td>
              <td className={cellCls}>{dateAr(p.paidAt ?? p.createdAt)}</td>
            </tr>
          ))}
        </Table>
        {payments && payments.length === limit && limit < PAYMENTS_MAX && (
          <Button kind="ghost" onClick={() => setLimit(Math.min(PAYMENTS_MAX, limit + 2 * PAYMENTS_STEP))}>
            تحميل المزيد
          </Button>
        )}
      </section>

      <section className="flex flex-col gap-4">
        <div>
          <h2 className="text-[20px] font-bold">من التسجيل للاشتراك</h2>
          <p className="text-[14px] text-text-muted">المدرسين اللي سجّلوا آخر 90 يوم، وصلوا لفين.</p>
        </div>
        <Card>
          <ol className="flex flex-col">
            {funnel &&
              [
                { key: 'signups', label: 'سجّلوا', count: funnel.signups },
                ...funnel.milestones.map((m) => ({ key: m.key, label: MILESTONE[m.key] ?? m.key, count: m.count })),
                { key: 'paid', label: 'اشتركوا بفلوس', count: funnel.paid },
              ].map((r) => {
                const share = funnel.signups ? Math.round((r.count / funnel.signups) * 100) : 0;
                return (
                  <li key={r.key} className="flex flex-col gap-1 py-2 text-[14px]">
                    <div className="flex justify-between gap-4">
                      <span>{r.label}</span>
                      <span>
                        <b>{r.count.toLocaleString('en-US')}</b> <span className="text-text-muted">({share}%)</span>
                      </span>
                    </div>
                    <div aria-hidden="true" className="h-2 overflow-hidden rounded-pill bg-hairline">
                      <div className="h-2 rounded-pill bg-primary" style={{ width: `${share}%` }} />
                    </div>
                  </li>
                );
              })}
          </ol>
        </Card>
      </section>

      {review && (
        <ReviewPayment
          p={review}
          onClose={() => setReview(null)}
          onDone={() => {
            loadPayments();
            loadSummary();
          }}
        />
      )}
    </div>
  );
}
