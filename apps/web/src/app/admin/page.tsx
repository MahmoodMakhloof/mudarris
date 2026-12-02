import type { Metadata } from 'next';
import { AdminDashboard } from './dashboard';

export const metadata: Metadata = { title: 'إدارة المنصّة', robots: { index: false, follow: false } };

// The admin session lives in browser memory (lib/admin-session.ts): the server renders the shell and the client
// sends the visitor to /admin/login when there is no session.
export default function AdminPage() {
  return <AdminDashboard />;
}
