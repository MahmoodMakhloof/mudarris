'use client';

import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import { useState } from 'react';
import { adminLogout } from '@/lib/admin-session';

const LINKS = [
  { href: '/admin', label: 'المعلّمين' },
  { href: '/admin/billing', label: 'الاشتراكات والمدفوعات' },
  { href: '/admin/referrals', label: 'الإحالات' },
];
/** The teachers' list owns its detail pages too. */
const isHere = (href: string, pathname: string) => (href === '/admin' ? pathname === '/admin' || pathname.startsWith('/admin/tenants') : pathname.startsWith(href));

export function AdminHeader() {
  const pathname = usePathname();
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const onLogin = pathname === '/admin/login';

  async function out() {
    setBusy(true);
    await adminLogout();
    router.replace('/admin/login');
  }

  return (
    <header className="bg-surface-inverse text-on-surface-inverse">
      <div className="mx-auto flex min-h-14 w-full max-w-6xl flex-wrap items-center gap-x-6 px-4 py-1">
        <Link href="/admin" className="font-display text-[18px] font-bold text-on-surface-inverse no-underline">
          إدارة المنصّة
        </Link>
        {!onLogin && (
          <nav aria-label="أقسام الإدارة" className="order-last flex w-full gap-5 overflow-x-auto md:order-none md:w-auto">
            {LINKS.map((l) => {
              const here = isHere(l.href, pathname);
              return (
                <Link
                  key={l.href}
                  href={l.href}
                  aria-current={here ? 'page' : undefined}
                  className={`inline-flex min-h-11 items-center border-b-2 text-[14px] whitespace-nowrap text-on-surface-inverse no-underline ${here ? 'border-gold font-semibold' : 'border-transparent'}`}
                >
                  {l.label}
                </Link>
              );
            })}
          </nav>
        )}
        {!onLogin && (
          <button
            type="button"
            onClick={() => void out()}
            disabled={busy}
            className="ms-auto min-h-11 cursor-pointer rounded-md border border-on-surface-inverse bg-transparent px-4 text-[14px] text-on-surface-inverse disabled:opacity-40"
          >
            تسجيل الخروج
          </button>
        )}
      </div>
    </header>
  );
}
