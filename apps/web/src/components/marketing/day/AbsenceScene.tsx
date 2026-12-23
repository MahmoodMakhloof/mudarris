'use client';

import type { HomeContent } from '@/content/home';
import { Icon } from '../Icons';
import { useEntrance } from './motion';
import { MarkTile } from './StudentCard';

const ICON = { present: 'check', late: 'clock', absent: 'close' } as const;

/** 4:15. Who did not come leaves the list as a notice on the family's phone. */
export function AbsenceScene({ absence }: { absence: HomeContent['day']['absence'] }) {
  const [ref, phase] = useEntrance<HTMLDivElement>();
  return (
    <div ref={ref} className="md-absence" data-phase={phase}>
      <ul className="md-roll md-paper">
        {absence.students.map((s) => (
          <li key={s.name}>
            <span className="md-roll__initial">{s.name[0]}</span>
            {s.name}
            <span className="md-state" data-state={s.state}>
              <Icon name={ICON[s.state]} size={18} stroke={s.state === 'late' ? 2.4 : 3} />
              {absence[s.state]}
            </span>
          </li>
        ))}
      </ul>
      <Note title={absence.note.title} body={absence.note.body} at={absence.note.at} />
    </div>
  );
}

/** A notification as it lands on a phone. */
export function Note({ title, body, at }: { title: string; body: string; at: string }) {
  return (
    <div className="md-note md-paper">
      <MarkTile size={52} />
      <p>
        <b>{title}</b>
        {body}
      </p>
      <small>{at}</small>
    </div>
  );
}
