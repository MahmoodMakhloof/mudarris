import type { ReactNode } from 'react';
import { Footer } from '@/components/ui/Footer';
import { Header } from '@/components/marketing/client-ui';

export default function MarketingLayout({ children }: { children: ReactNode }) {
  return (
    <>
      <a
        href="#main"
        className="sr-only focus:not-sr-only focus:absolute focus:start-4 focus:top-4 focus:z-10 focus:rounded-md focus:bg-surface focus:px-4 focus:py-2"
      >
        تخطّى للمحتوى
      </a>
      <Header />
      <main id="main">{children}</main>
      <Footer />
    </>
  );
}
