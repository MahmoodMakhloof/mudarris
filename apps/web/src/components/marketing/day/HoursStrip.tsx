'use client';

import { useEffect, useState } from 'react';
import type { Accent } from '@/content/home';

export type Hour = { id: string; accent: Accent; time: string; tab: string };

/** The day in one line: a link to every hour, which stays on top while the day is read and marks the hour on screen. */
export function HoursStrip({ label, hours }: { label: string; hours: Hour[] }) {
  const [now, setNow] = useState<string | null>(null);

  useEffect(() => {
    if (!('IntersectionObserver' in window)) return;
    const on = new Set<string>();
    // A thin line just above the middle of the window: one scene crosses it at a time.
    const io = new IntersectionObserver(
      (entries) => {
        for (const e of entries) {
          if (e.isIntersecting) on.add(e.target.id);
          else on.delete(e.target.id);
        }
        setNow([...on].at(-1) ?? null);
      },
      { rootMargin: '-45% 0px -50% 0px' },
    );
    for (const h of hours) {
      const scene = document.getElementById(h.id);
      if (scene) io.observe(scene);
    }
    return () => io.disconnect();
  }, [hours]);

  return (
    <nav aria-label={label} className="md-strip">
      {hours.map((h, i) => (
        <a key={h.id} href={`#${h.id}`} data-accent={h.accent} aria-current={now === h.id ? 'location' : undefined} style={{ '--i': i } as React.CSSProperties}>
          <b>{h.time}</b> {h.tab}
        </a>
      ))}
    </nav>
  );
}
