import type { Metadata } from 'next';
import { ResetForm } from './reset-form';

// Static shell. Headers (next.config via security-headers.ts): Referrer-Policy no-referrer, Cache-Control
// no-store, baseline CSP with no third-party origin. Nothing here may add a <Script>, an external <link> or analytics.
export const dynamic = 'force-static';

export const metadata: Metadata = {
  title: 'كلمة سر جديدة',
  robots: { index: false, follow: false },
};

export default function ResetPasswordPage() {
  return <ResetForm />;
}
