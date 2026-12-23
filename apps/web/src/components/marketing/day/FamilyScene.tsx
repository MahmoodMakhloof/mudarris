'use client';

import type { HomeContent } from '@/content/home';
import { AppShot } from '../AppShot';
import { Note } from './AbsenceScene';
import { useEntrance } from './motion';

/** 10:00. The family's phone, and the three notices of the day as they arrived: the oldest lands first. */
export function FamilyScene({ family }: { family: HomeContent['day']['family'] }) {
  const [ref, phase] = useEntrance<HTMLDivElement>(0.25);
  return (
    <div ref={ref} className="md-family" data-phase={phase}>
      <AppShot shot="family-home" alt={family.shotAlt} />
      <div className="md-family__notes">
        {family.notes.map((n) => (
          <Note key={n.title} {...n} />
        ))}
      </div>
    </div>
  );
}
