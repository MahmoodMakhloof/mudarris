'use client';

import type { HomeContent } from '@/content/home';
import { useEntrance, useProgress } from './motion';

/** 11:00. The day in three numbers. */
export function DayTotals({ totals }: { totals: HomeContent['day']['close']['totals'] }) {
  const [ref, phase] = useEntrance<HTMLUListElement>();
  const p = useProgress(phase === 'play', 1300);
  return (
    <ul ref={ref} className="md-totals">
      {totals.map((t) => (
        <li key={t.label} data-accent={t.accent}>
          <b>
            {Math.round(t.value * (phase === 'rest' ? 1 : p)).toLocaleString('en-US')}
            {t.unit && <small> {t.unit}</small>}
          </b>
          {t.label}
        </li>
      ))}
    </ul>
  );
}
