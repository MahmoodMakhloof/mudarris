'use client';

import type { HomeContent } from '@/content/home';
import { Icon } from '../Icons';
import { useLoop, useMotion, useOnScreen } from './motion';
import { StudentCard } from './StudentCard';

// The card comes in, is read, is counted, and leaves.
const STEPS = [620, 720, 1350, 420] as const;
const COUNTED = 2;
const BEFORE = 24; // already in when the picture starts

/** 3:50. One card after another, and every one is a name and a tick. */
export function DoorScene({ door }: { door: HomeContent['day']['door'] }) {
  const motion = useMotion();
  const [ref, on] = useOnScreen<HTMLDivElement>(0.35);
  const { step, round } = useLoop(motion && on, STEPS) ?? { step: COUNTED, round: 0 };
  const all = door.students;
  const card = all[round % all.length];
  // The line at the bottom keeps the last student until the next one is counted.
  const last = step >= COUNTED ? round : Math.max(0, round - 1);
  return (
    <div ref={ref} className="md-door" data-step={step}>
      <p className="md-door__head">
        <span>{door.title}</span>
        <span>
          <b>{BEFORE + (round % all.length) + (step >= COUNTED ? 1 : 0)}</b> {door.of}
        </span>
      </p>
      <div className="md-idcard md-paper">
        <StudentCard title={door.card} name={card.name} code={`${door.code} ${card.code}`} />
      </div>
      <span className="md-door__frame">
        <i />
        <i />
        <i />
        <i />
      </span>
      <span className="md-door__line" />
      <p className="md-door__in md-paper">
        <span className="md-tick">
          <Icon name="check" stroke={3} />
        </span>
        {`${all[last % all.length].name}، ${all[last % all.length].came}`}
        <small>{`3:${52 + (last % all.length)} ${door.pm}`}</small>
      </p>
    </div>
  );
}
