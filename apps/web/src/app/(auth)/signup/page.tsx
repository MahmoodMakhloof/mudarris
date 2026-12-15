import type { Metadata } from 'next';
import { SignupForm } from './signup-form';

// TURNSTILE_SITE_KEY is read at request time (one image for every environment); empty means no widget (dev/e2e).
export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'ابدأ مجاناً',
  description: 'اعمل حسابك على مدرّس في دقيقة.',
  alternates: { canonical: '/signup' },
};

export default function SignupPage() {
  return <SignupForm siteKey={process.env.TURNSTILE_SITE_KEY ?? ''} />;
}
