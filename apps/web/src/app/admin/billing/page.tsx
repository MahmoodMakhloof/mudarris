import type { Metadata } from 'next';
import { BillingView } from './billing-view';

// Private route: rendered per request so the no-store header from next.config is never replaced by a prerender's
// cache headers.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = { title: 'الاشتراكات والمدفوعات', robots: { index: false, follow: false } };

export default function AdminBillingPage() {
  return <BillingView />;
}
