import type { Metadata } from 'next';
import { AdminDashboard } from './dashboard';

// Private route: rendered per request so the no-store header from next.config is never replaced by a prerender's
// cache headers.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = { title: 'إدارة المنصّة', robots: { index: false, follow: false } };

// The admin session lives in browser memory (lib/admin-session.ts): the server renders the shell and the client
// sends the visitor to /admin/login when there is no session.
export default function AdminPage() {
  return <AdminDashboard />;
}
