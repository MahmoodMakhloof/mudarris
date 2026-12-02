import type { Metadata } from 'next';
import type { ReactNode } from 'react';
import { AdminHeader } from './admin-header';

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
