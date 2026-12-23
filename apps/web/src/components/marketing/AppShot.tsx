import type { ReactNode } from 'react';
import type { Section } from '@/content/home';

/** The colour of a section of the app: its tint behind, its own colour in front. */
export const sectionTint = (s: Section) => ({ background: `var(--md-${s}-soft)`, color: `var(--md-${s})` });

export function Tile({ section, children }: { section: Section; children: ReactNode }) {
  return (
    <span className="inline-flex size-12 shrink-0 items-center justify-center rounded-md" style={sectionTint(section)}>
      {children}
    </span>
  );
}

// Pictures of the real apps over made-up data, 720 x 1480 (test/screens/site_shots_test.dart in each app draws them).
export function AppShot({ shot, alt, eager = false, className }: { shot: string; alt: string; eager?: boolean; className?: string }) {
  return (
    <div className={['md-phone', className ?? ''].filter(Boolean).join(' ')}>
      {/* eslint-disable-next-line @next/next/no-img-element -- already sized and compressed; next/image would add a runtime cost on the VPS */}
      <img src={`/app/${shot}.webp`} alt={alt} width={720} height={1480} loading={eager ? 'eager' : 'lazy'} fetchPriority={eager ? 'high' : undefined} decoding="async" />
    </div>
  );
}
