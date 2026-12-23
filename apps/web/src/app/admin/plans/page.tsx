import type { Metadata } from 'next';
import { PlansView } from './plans-view';

// Private route: rendered per request so the no-store header from next.config is never replaced by a prerender's
// cache headers.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = { title: 'الباقات', robots: { index: false, follow: false } };

export default function AdminPlansPage() {
  return <PlansView />;
}
