import type { Metadata } from 'next';
import { cleanRef } from '@/lib/referral';
import { SignupForm } from './signup-form';

// TURNSTILE_SITE_KEY is read at request time (one image for every environment); empty means no widget (dev/e2e).
export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'ابدأ مجاناً',
  description: 'اعمل حسابك على مدرّس في دقيقة.',
  alternates: { canonical: '/signup' },
};

export default async function SignupPage({ searchParams }: { searchParams: Promise<{ ref?: string | string[] }> }) {
  return <SignupForm siteKey={process.env.TURNSTILE_SITE_KEY ?? ''} referral={cleanRef((await searchParams).ref)} />;
}
