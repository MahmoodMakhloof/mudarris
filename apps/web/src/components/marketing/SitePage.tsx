import type { ReactNode } from 'react';
import { Header } from '@/components/ui/Header';
import type { Accent } from '@/content/home';
import './marketing.css';

/**
 * A marketing page. With an `accent` the header is part of the page's top band, so the band under it (TopBand, Hero)
 * must use the same one; without it the header is plain.
 */
export function SitePage({ accent, children }: { accent?: Accent; children: ReactNode }) {
  return (
    <>
      <Header accent={accent} />
      <main id="main">{children}</main>
    </>
  );
}
