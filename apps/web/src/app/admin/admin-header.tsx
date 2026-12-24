'use client';

import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import { useState } from 'react';
import { Logo } from '@/components/ui/Logo';
import { adminLogout } from '@/lib/admin-session';

const LINKS = [
  { href: '/admin', label: 'المدرسين' },
  { href: '/admin/billing', label: 'الاشتراكات والمدفوعات' },
  { href: '/admin/plans', label: 'الباقات' },
  { href: '/admin/referrals', label: 'الإحالات' },
  { href: '/admin/consent', label: 'موافقة ولي الأمر' },
  { href: '/admin/contact', label: 'بيانات التواصل' },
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
    <header className="border-b border-hairline bg-surface text-text">
      <div className="mx-auto flex min-h-14 w-full max-w-6xl flex-wrap items-center gap-x-6 px-4 py-1">
        <Link href="/admin" className="inline-flex min-h-11 items-center gap-2.5 text-[17px] font-bold text-text no-underline">
          <span aria-hidden="true" className="inline-flex">
            <Logo variant="icon" size={30} />
          </span>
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
                  className={`inline-flex min-h-11 items-center border-b-2 text-[14px] whitespace-nowrap no-underline ${here ? 'border-primary font-semibold text-primary-text' : 'border-transparent text-text-muted hover:text-text'}`}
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
            className="ms-auto min-h-11 cursor-pointer rounded-md border border-outline bg-surface px-4 text-[14px] font-medium text-text hover:bg-surface-sunken disabled:opacity-40"
          >
            تسجيل الخروج
          </button>
        )}
      </div>
    </header>
  );
}
