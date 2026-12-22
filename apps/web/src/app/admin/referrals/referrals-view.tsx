'use client';

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Pill } from '@/components/ui/Pill';
import { adminFetch } from '@/lib/admin-session';
import { ApiError } from '@/lib/api';
import { REWARD_STATUS_LABEL, REWARD_STATUS_TONE, dateAr, referralSourceAr, type RewardStatus } from '../format';
import { ActionDialog, Alert, SelectField, Table, cellCls, linkCls, rowButtonCls, rowCls } from '../ui';

type Referral = {
  id: string;
  referrerTenantId: string;
  referrerName: string;
  referredTenantId: string;
  referredName: string;
  source: string;
  status: RewardStatus;
  months: number;
  createdAt: string;
  /** Set once an admin has decided on a held reward; a rejected one stays `held_fraud`. */
  resolution: 'grant' | 'reject' | null;
};
const STATUSES: RewardStatus[] = ['held_fraud', 'granted', 'pending', 'capped'];

function ReviewReferral({ r, onClose, onDone }: { r: Referral; onClose: () => void; onDone: () => void }) {
  const [decision, setDecision] = useState<'grant' | 'reject'>('grant');
  return (
    <ActionDialog
      title="مراجعة مكافأة"
      confirm={decision === 'grant' ? 'اصرف المكافأة' : 'ارفض المكافأة'}
      kind={decision === 'grant' ? 'primary' : 'danger'}
      onClose={onClose}
      onConfirm={async (reason) => {
        await adminFetch(`/admin/referrals/${r.id}/resolve`, { method: 'POST', body: JSON.stringify({ decision, reason }) });
        onDone();
      }}
    >
      <p>
        «{r.referrerName}» رشّح «{r.referredName}». المكافأة وقفت لأن الحسابين شكلهم لنفس الشخص (نفس الإيميل أو الموبايل أو كارت الدفع).
      </p>
      <SelectField label="القرار" value={decision} onChange={(e) => setDecision(e.target.value as 'grant' | 'reject')}>
        <option value="grant">شخصين مختلفين: اصرف المكافأة</option>
        <option value="reject">نفس الشخص: ارفضها</option>
      </SelectField>
      <p className="text-[13px]">القرار نهائي ومينفعش يتغيّر بعد كده.</p>
    </ActionDialog>
  );
}

export function ReferralsView() {
  const [status, setStatus] = useState('');
  const [rows, setRows] = useState<Referral[] | null>(null);
  const [failed, setFailed] = useState(false);
  const [review, setReview] = useState<Referral | null>(null);

  const load = useCallback(() => {
    let live = true;
    adminFetch<{ referrals: Referral[] }>(`/admin/referrals${status ? `?status=${status}` : ''}`).then(
      (r) => live && setRows(r.referrals),
      (e) => live && !(e instanceof ApiError && e.status === 401) && setFailed(true),
    );
    return () => {
      live = false;
    };
  }, [status]);
  useEffect(load, [load]);

  return (
    <div className="flex flex-col gap-6">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h1 className="font-display text-[24px] font-bold">مكافآت الإحالة</h1>
          <p className="text-[14px] text-text-muted">شهر هدية للمعلّم اللي رشّح وللي اترشّح، بعد أول دفعة.</p>
        </div>
        <div className="min-w-44">
          <SelectField label="الحالة" value={status} onChange={(e) => setStatus(e.target.value)}>
            <option value="">الكل</option>
            {STATUSES.map((s) => (
              <option key={s} value={s}>
                {REWARD_STATUS_LABEL[s]}
              </option>
            ))}
          </SelectField>
        </div>
      </div>
      {failed && <Alert>مش قادرين نحمّل المكافآت، حدّث الصفحة</Alert>}
      <Table head={['رشّح', 'اترشّح', 'الحالة', 'عن طريق', 'شهور', 'التاريخ']} minWidth="min-w-[720px]" empty={rows?.length === 0}>
        {rows?.map((r) => (
          <tr key={r.id} className={rowCls}>
            <td className={cellCls}>
              <Link href={`/admin/tenants/${r.referrerTenantId}`} className={linkCls}>
                {r.referrerName}
              </Link>
            </td>
            <td className={cellCls}>
              <Link href={`/admin/tenants/${r.referredTenantId}`} className={linkCls}>
                {r.referredName}
              </Link>
            </td>
            <td className={cellCls}>
              <div className="flex flex-wrap items-center gap-2">
                {r.resolution === 'reject' ? <Pill>مرفوضة</Pill> : <Pill tone={REWARD_STATUS_TONE[r.status]}>{REWARD_STATUS_LABEL[r.status]}</Pill>}
                {r.status === 'held_fraud' && !r.resolution && (
                  <button type="button" onClick={() => setReview(r)} className={rowButtonCls}>
                    راجع
                  </button>
                )}
              </div>
            </td>
            <td className={cellCls}>{referralSourceAr(r.source)}</td>
            <td className={cellCls}>{r.months}</td>
            <td className={cellCls}>{dateAr(r.createdAt)}</td>
          </tr>
        ))}
      </Table>
      {review && <ReviewReferral r={review} onClose={() => setReview(null)} onDone={load} />}
    </div>
  );
}
