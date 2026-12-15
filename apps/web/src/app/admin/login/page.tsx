import type { Metadata } from 'next';
import { safeAdminNext } from '@/lib/admin-session';
import { AdminLoginForm } from './login-form';

// Private route: rendered per request so the no-store header from next.config is never replaced by a prerender's
// cache headers.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = { title: 'دخول الإدارة', robots: { index: false, follow: false } };

export default async function AdminLoginPage({ searchParams }: { searchParams: Promise<{ next?: string | string[] }> }) {
  const { next } = await searchParams;
  return (
    <div className="mx-auto w-full max-w-md rounded-card border border-hairline bg-surface p-6 shadow-[var(--md-shadow-card)] md:p-8">
      <AdminLoginForm next={safeAdminNext(Array.isArray(next) ? next[0] : next)} />
    </div>
  );
}
