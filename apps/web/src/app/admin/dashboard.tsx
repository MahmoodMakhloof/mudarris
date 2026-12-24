'use client';

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Card } from '@/components/ui/Card';
import { KeyNumber } from '@/components/ui/KeyNumber';
import { Pill } from '@/components/ui/Pill';
import { adminFetch } from '@/lib/admin-session';
import { ApiError } from '@/lib/api';
import { STATUS_LABEL, STATUS_TONE, dateAr, pageWindow, relativeAr, type TenantStatus } from './format';
import { Newcomers, type Newcomer } from './reach';

const PAGE_SIZE = 25;
const STATUSES: TenantStatus[] = ['active', 'trial', 'past_due', 'suspended', 'cancelled'];

type Stats = { tenantsByStatus: Record<TenantStatus, number>; signups7d: number; signups30d: number; activeStudentsTotal: number };
type Row = {
  id: string;
  slug: string | null;
  displayName: string;
  status: TenantStatus;
  createdAt: string;
  staffCount: number;
  activeStudents: number;
  lastActivityAt: string | null;
};
type List = { items: Row[]; total: number; page: number };
type Erasure = { tenantId: string; displayName: string; ownerEmail: string | null; requestedAt: string };

function Tile({ label, value, note }: { label: string; value: number | undefined; note?: string }) {
  return (
    <Card className="flex flex-col gap-1">
      <span className="text-[13px] text-text-muted">{label}</span>
      {/* No stats yet (loading or failed): a dash, never a misleading 0. */}
      {value === undefined ? <span className="text-[32px] leading-[1.2] text-text-muted">—</span> : <KeyNumber value={value} className="text-[32px] leading-[1.2]" />}
      {note && <span className="text-[13px] text-text-muted">{note}</span>}
    </Card>
  );
}

/** Teachers waiting to be erased. The panel only tells: nothing here can erase anybody. */
function Erasures({ items }: { items: Erasure[] }) {
  return (
    <section aria-labelledby="erasures" className="flex flex-col gap-3 rounded-card border border-warn bg-surface p-5">
      <h2 id="erasures" className="text-[18px] font-bold">
        طلبوا مسح حسابهم
      </h2>
      <p className="max-w-[70ch] text-[14px] text-text-muted">
        المسح مبيرجعش، عشان كده بيتعمل من السيرفر مش من هنا. اتأكد من المدرس الأول، وبعدها شغّل الأمر اللي تحت اسمه.
      </p>
      <ul className="flex flex-col divide-y divide-hairline">
        {items.map((e) => (
          <li key={e.tenantId} className="flex flex-col gap-1 py-3 last:pb-0">
            <span>
              <Link href={`/admin/tenants/${e.tenantId}`} className="font-semibold text-text underline underline-offset-4">
                {e.displayName}
              </Link>{' '}
              <span className="text-[14px] text-text-muted">من {dateAr(e.requestedAt)}</span>
            </span>
            <code dir="ltr" className="self-start rounded-sm bg-bg px-2 py-1 text-start font-mono text-[13px] break-all select-all">
              mudarris erase-teacher {e.ownerEmail}
            </code>
          </li>
        ))}
      </ul>
    </section>
  );
}

const fieldCls =
  'min-h-11 rounded-md border border-hairline bg-surface px-3 text-[15px] text-text focus-visible:outline-2 focus-visible:outline-focus';

export function AdminDashboard() {
  const [q, setQ] = useState('');
  const [debouncedQ, setDebouncedQ] = useState('');
  const [status, setStatus] = useState('');
  const [page, setPage] = useState(1);
  const [ready, setReady] = useState(false);
  const [stats, setStats] = useState<Stats | null>(null);
  const [list, setList] = useState<List | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [statsError, setStatsError] = useState(false);
  const [erasures, setErasures] = useState<Erasure[]>([]);
  const [newcomers, setNewcomers] = useState<{ steps: string[]; items: Newcomer[] } | null>(null);

  // URL state in, once.
  useEffect(() => {
    const p = new URLSearchParams(window.location.search);
    const initialQ = p.get('q') ?? '';
    // eslint-disable-next-line react-hooks/set-state-in-effect -- URL state read once on mount
    setQ(initialQ);
    setDebouncedQ(initialQ);
    setStatus(STATUSES.includes(p.get('status') as TenantStatus) ? (p.get('status') as string) : '');
    setPage(Math.max(1, Number(p.get('page')) || 1));
    setReady(true);
  }, []);

  // Search is debounced 300 ms; a new search goes back to page 1.
  useEffect(() => {
    if (!ready || q === debouncedQ) return;
    const t = setTimeout(() => {
      setDebouncedQ(q);
      setPage(1);
    }, 300);
    return () => clearTimeout(t);
  }, [q, debouncedQ, ready]);

  useEffect(() => {
    if (!ready) return;
    const failed = (e: unknown) => {
      if (!(e instanceof ApiError && e.status === 401)) setStatsError(true);
    };
    adminFetch<Stats>('/admin/stats').then(setStats, failed);
    adminFetch<{ items: Erasure[] }>('/admin/erasures').then((r) => setErasures(r.items), failed);
    adminFetch<{ steps: string[]; items: Newcomer[] }>('/admin/newcomers').then(setNewcomers, failed);
  }, [ready]);

  useEffect(() => {
    if (!ready) return;
    const p = new URLSearchParams();
    if (debouncedQ) p.set('q', debouncedQ);
    if (status) p.set('status', status);
    if (page > 1) p.set('page', String(page));
    const qs = p.toString();
    window.history.replaceState(null, '', qs ? `/admin?${qs}` : '/admin');
    let live = true;
    // eslint-disable-next-line react-hooks/set-state-in-effect -- clears the previous error before refetching
    setError(null);
    adminFetch<List>(`/admin/tenants${qs ? `?${qs}` : ''}`).then(
      (r) => live && setList(r),
      (e) => live && !(e instanceof ApiError && e.status === 401) && setError('مش قادرين نحمّل القائمة، جرّب تاني'),
    );
    return () => {
      live = false;
    };
  }, [ready, debouncedQ, status, page]);

  const pages = list ? Math.max(1, Math.ceil(list.total / PAGE_SIZE)) : 1;

  return (
    <div className="flex flex-col gap-8">
      {statsError && (
        <p role="alert" className="rounded-md bg-warn-soft px-4 py-3 text-warn">
          جزء من الصفحة محمّلش، جرّب تاني
        </p>
      )}
      {erasures.length > 0 && <Erasures items={erasures} />}
      <section aria-label="إحصائيات المنصّة" className="grid grid-cols-2 gap-4 md:grid-cols-4">
        <Tile label="مدرسين مشتركين" value={stats?.tenantsByStatus.active} />
        <Tile label="في التجربة" value={stats?.tenantsByStatus.trial} />
        <Tile label="سجّلوا آخر 7 أيام" value={stats?.signups7d} note={stats ? `${stats.signups30d.toLocaleString('en-US')} آخر 30 يوم` : undefined} />
        <Tile label="طلاب عند المدرسين" value={stats?.activeStudentsTotal} />
      </section>

      {newcomers && newcomers.items.length > 0 && <Newcomers {...newcomers} />}

      <section className="flex flex-col gap-4">
        <h1 className="text-[24px] font-bold">المدرسين</h1>
        <div className="flex flex-col gap-3">
          <input
            type="search"
            aria-label="بحث"
            placeholder="الاسم أو الموبايل أو الإيميل أو الرابط"
            value={q}
            onChange={(e) => setQ(e.target.value)}
            className={fieldCls}
          />
          <div role="group" aria-label="الحالة" className="flex flex-wrap gap-2">
            {['', ...STATUSES].map((s) => {
              const n = s && stats?.tenantsByStatus[s as TenantStatus];
              return (
                <button
                  key={s}
                  type="button"
                  aria-pressed={status === s}
                  onClick={() => {
                    setStatus(s);
                    setPage(1);
                  }}
                  className={`min-h-10 cursor-pointer rounded-pill border px-3.5 text-[14px] focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus ${status === s ? 'border-primary bg-primary font-semibold text-on-primary' : 'border-hairline bg-surface text-text'}`}
                >
                  {s ? STATUS_LABEL[s as TenantStatus] : 'الكل'}
                  {n ? ` ${n.toLocaleString('en-US')}` : ''}
                </button>
              );
            })}
          </div>
        </div>
        {error && (
          <p role="alert" className="rounded-md bg-warn-soft px-4 py-3 text-warn">
            {error}
          </p>
        )}
        <div className="overflow-x-auto rounded-card border border-hairline bg-surface">
          <table className="w-full min-w-[760px] border-collapse text-start text-[14px]">
            <thead>
              <tr className="border-b border-hairline text-text-muted">
                {['الاسم', 'الرابط', 'الحالة', 'الطلاب', 'المساعدين', 'آخر نشاط', 'تاريخ التسجيل'].map((h) => (
                  <th key={h} scope="col" className="px-3 py-3 text-start font-semibold">
                    {h}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {list?.items.map((t) => (
                <tr key={t.id} className="border-b border-hairline last:border-0">
                  <td className="px-3 py-3">
                    <Link href={`/admin/tenants/${t.id}`} className="font-semibold text-text underline underline-offset-4">
                      {t.displayName}
                    </Link>
                  </td>
                  <td className="px-3 py-3" dir="ltr">
                    {t.slug ?? '—'}
                  </td>
                  <td className="px-3 py-3">
                    <Pill tone={STATUS_TONE[t.status]}>{STATUS_LABEL[t.status]}</Pill>
                  </td>
                  <td className="px-3 py-3">{t.activeStudents.toLocaleString('en-US')}</td>
                  {/* staffCount is the tenant's active memberships, owner included (admin_list_tenants), so assistants = staffCount - 1 */}
                  <td className="px-3 py-3">{Math.max(0, t.staffCount - 1).toLocaleString('en-US')}</td>
                  <td className="px-3 py-3">{relativeAr(t.lastActivityAt)}</td>
                  <td className="px-3 py-3">{dateAr(t.createdAt)}</td>
                </tr>
              ))}
              {list && list.items.length === 0 && (
                <tr>
                  <td colSpan={7} className="px-3 py-8 text-center text-text-muted">
                    مفيش نتائج
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
        {list && (
          <nav aria-label="الصفحات" className="flex flex-wrap items-center gap-3 text-[14px]">
            <button type="button" disabled={page <= 1} onClick={() => setPage(page - 1)} className={`${fieldCls} cursor-pointer disabled:opacity-40`}>
              السابق
            </button>
            {pageWindow(page, pages).map((n) => (
              <button
                key={n}
                type="button"
                aria-current={n === page ? 'page' : undefined}
                aria-label={`صفحة ${n}`}
                onClick={() => setPage(n)}
                className={`${fieldCls} min-w-11 cursor-pointer ${n === page ? 'border-primary font-bold' : ''}`}
              >
                {n}
              </button>
            ))}
            <button type="button" disabled={page >= pages} onClick={() => setPage(page + 1)} className={`${fieldCls} cursor-pointer disabled:opacity-40`}>
              التالي
            </button>
            <span className="text-text-muted">الإجمالي {list.total.toLocaleString('en-US')}</span>
          </nav>
        )}
      </section>
    </div>
  );
}
