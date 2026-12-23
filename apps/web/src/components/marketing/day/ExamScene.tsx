'use client';

import type { HomeContent } from '@/content/home';
import { Icon } from '../Icons';
import { useLoop, useMotion, useOnScreen } from './motion';

// Four looks at how far everyone has got, then the marks (which come once the teacher's device is online).
const STEPS = [1250, 1250, 1250, 1250, 4200] as const;
const MARKED = 4;
// Question reached by each student (in the order of their marks), and where they sit in the list until then.
const REACHED = [
  [4, 7, 5, 9, 8],
  [11, 12, 10, 14, 13],
  [17, 20, 16, 19, 20],
  [20, 20, 20, 20, 20],
];
const SEAT = [3, 0, 4, 2, 1];

/** 8:00. They answer with no signal; the marks and the order come after. */
export function ExamScene({ exam }: { exam: HomeContent['day']['exam'] }) {
  const motion = useMotion();
  const [ref, on] = useOnScreen<HTMLDivElement>(0.35);
  const step = useLoop(motion && on, STEPS, 900)?.step ?? MARKED;
  const marked = step === MARKED;
  return (
    <div ref={ref} className="md-exam md-paper" data-marked={marked}>
      <p className="md-exam__head">
        <b>{exam.title}</b>
        <span>
          <Icon name={marked ? 'checks' : 'offline'} size={18} stroke={2.2} />
          {marked ? exam.marked : exam.offline}
        </span>
      </p>
      <ol>
        {exam.students.map((s, i) => {
          const at = marked ? s.mark : REACHED[step][i];
          return (
            <li key={s.name} style={{ '--at': marked ? i : SEAT[i], '--done': `${at * 5}%` } as React.CSSProperties}>
              <span className="md-exam__place">{i + 1}</span>
              {s.name}
              <span className="md-exam__track" />
              <span className="md-exam__score">{marked ? `${at} ${exam.of}` : at === 20 ? exam.handedIn : `${exam.question} ${at}`}</span>
            </li>
          );
        })}
      </ol>
    </div>
  );
}
