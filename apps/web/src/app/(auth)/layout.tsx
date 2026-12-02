import Link from 'next/link';
import type { ReactNode } from 'react';
import { Logo } from '@/components/ui/Logo';

// Focused shell for the auth pages: logo home link and one card. No third-party anything (reset-password lives here).
export default function AuthLayout({ children }: { children: ReactNode }) {
  return (
    <div className="flex min-h-screen flex-col items-center bg-bg px-4 py-10 md:py-16">
      <Link href="/" aria-label="الرئيسية" className="mb-8 inline-flex min-h-11 items-center">
        <Logo variant="wordmark" size={40} />
      </Link>
      <main id="main" className="w-full max-w-md">
        {/* Same surface as <Card>, with roomier padding (Card's p-4 would conflict with an override). */}
        <div className="rounded-card border border-hairline bg-surface p-6 shadow-[var(--md-shadow-card)] md:p-8">{children}</div>
      </main>
    </div>
  );
}
