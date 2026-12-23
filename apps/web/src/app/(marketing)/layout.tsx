import type { ReactNode } from 'react';
import { Footer } from '@/components/ui/Footer';

// The header and <main> come from each page (SitePage), because the header takes the colour of the page's top band.
export default function MarketingLayout({ children }: { children: ReactNode }) {
  return (
    <>
      <a
        href="#main"
        className="sr-only focus:not-sr-only focus:absolute focus:start-4 focus:top-4 focus:z-30 focus:rounded-md focus:bg-surface focus:px-4 focus:py-2 focus:text-text"
      >
        تخطّى للمحتوى
      </a>
      {children}
      <Footer />
    </>
  );
}
