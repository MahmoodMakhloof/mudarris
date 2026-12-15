import type { Metadata } from 'next';
import { EditorClient } from './editor-client';

export const metadata: Metadata = { title: 'صفحتك', robots: { index: false, follow: false } };

// The session lives in browser memory (lib/session.ts), so the server renders only the shell; the editor client
// loads the profile and sends the visitor to /login?next=/dashboard when there is no session.
export default async function DashboardPage({ searchParams }: { searchParams: Promise<{ welcome?: string | string[] }> }) {
  const sp = await searchParams;
  return <EditorClient welcome={sp.welcome === '1'} />;
}
