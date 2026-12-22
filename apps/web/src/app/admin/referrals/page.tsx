import type { Metadata } from 'next';
import { ReferralsView } from './referrals-view';

// Private route: rendered per request so the no-store header from next.config is never replaced by a prerender's
// cache headers.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = { title: 'مكافآت الإحالة', robots: { index: false, follow: false } };

export default function AdminReferralsPage() {
  return <ReferralsView />;
}
