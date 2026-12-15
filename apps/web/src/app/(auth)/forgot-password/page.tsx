import type { Metadata } from 'next';
import { ForgotForm } from './forgot-form';

export const dynamic = 'force-static';

export const metadata: Metadata = {
  title: 'نسيت كلمة السر',
  robots: { index: false, follow: true },
};

export default function ForgotPasswordPage() {
  return <ForgotForm />;
}
