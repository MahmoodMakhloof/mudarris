import type { Metadata } from 'next';
import type { ReactNode } from 'react';
import { AdminHeader } from './admin-header';

// Private route: rendered per request so the no-store header from next.config is never replaced by a prerender's
// cache headers.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = { title: 'إدارة المنصّة', robots: { index: false, follow: false } };

export default function AdminLayout({ children }: { children: ReactNode }) {
  return (
    <div className="min-h-screen bg-bg text-text">
      <AdminHeader />
      <main id="main" className="mx-auto w-full max-w-6xl px-4 py-8">
        {children}
      </main>
    </div>
  );
}
