'use client';

import { useEntrance, useProgress } from './motion';

const minutes = (time: string) => {
  const [h, m] = time.split(':').map(Number);
  return h * 60 + m;
};

/** The hour of a scene. It runs forward from the scene before the first time it is reached. */
export function Clock({ time, from }: { time: string; from: string }) {
  const [ref, phase] = useEntrance<HTMLElement>();
  const p = useProgress(phase === 'play', 1100);
  const [a, b] = [minutes(from), minutes(time)];
  const now = Math.round(phase === 'rest' ? b : a + (b - a) * p);
  return (
    // The hour is always there for a screen reader; only its drawing runs, in the room of the hour it ends on, so the
    // word beside it stays where it is.
    <b ref={ref} className="md-time__clock" dir="ltr" data-time={time}>
      <span className="sr-only">{time}</span>
      <span aria-hidden="true" className="md-time__now">{`${Math.floor(now / 60)}:${String(now % 60).padStart(2, '0')}`}</span>
    </b>
  );
}
