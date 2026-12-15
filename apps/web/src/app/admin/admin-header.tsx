'use client';

import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import { useState } from 'react';
import { adminLogout } from '@/lib/admin-session';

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
      <div className="mx-auto flex min-h-14 w-full max-w-6xl items-center justify-between gap-4 px-4">
        <Link href="/admin" className="font-display text-[18px] font-bold text-on-surface-inverse no-underline">
          إدارة المنصّة
        </Link>
        {!onLogin && (
          <button
            type="button"
            onClick={() => void out()}
            disabled={busy}
            className="min-h-11 cursor-pointer rounded-md border border-on-surface-inverse bg-transparent px-4 text-[14px] text-on-surface-inverse disabled:opacity-40"
          >
            تسجيل الخروج
          </button>
        )}
      </div>
    </header>
  );
}
