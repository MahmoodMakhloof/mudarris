import type { Metadata } from 'next';
import { ResetForm } from './reset-form';

// Rendered per request (not prerendered): a static page's own cache headers could replace the no-store header.
// Headers (next.config via security-headers.ts): Referrer-Policy no-referrer, Cache-Control
// no-store, baseline CSP with no third-party origin. Nothing here may add a <Script>, an external <link> or analytics.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'كلمة سر جديدة',
  robots: { index: false, follow: false },
};

export default function ResetPasswordPage() {
  return <ResetForm />;
}
