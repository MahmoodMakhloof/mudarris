import type { Metadata } from 'next';
import { safeNext } from '@/lib/session';
import { LoginForm } from './login-form';

export const metadata: Metadata = {
  title: 'تسجيل الدخول',
  alternates: { canonical: '/login' },
};

type Props = { searchParams: Promise<{ next?: string | string[] }> };

export default async function LoginPage({ searchParams }: Props) {
  const { next } = await searchParams;
  // Same-origin paths only (`/x`, never `//host` or `/\host`); anything else lands on /dashboard.
  return <LoginForm next={safeNext(Array.isArray(next) ? next[0] : next)} />;
}
