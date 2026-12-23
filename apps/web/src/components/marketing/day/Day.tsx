import Link from 'next/link';
import type { ReactNode } from 'react';
import { Button } from '@/components/ui/Button';
import type { HomeContent, SceneKey } from '@/content/home';
import { AbsenceScene } from './AbsenceScene';
import { Clock } from './Clock';
import { DayTotals } from './DayTotals';
import { DoorScene } from './DoorScene';
import { ExamScene } from './ExamScene';
import { FamilyScene } from './FamilyScene';
import { HoursStrip } from './HoursStrip';
import { PaymentScene } from './PaymentScene';

// The first clock starts here, before the first scene's hour.
const OPENING = '3:00';

/** A working day at the centre, hour by hour. Each hour is one colour, one claim, and the app doing it. */
export function Day({ day }: { day: HomeContent['day'] }) {
  const picture: Record<Exclude<SceneKey, 'close'>, ReactNode> = {
    door: <DoorScene door={day.door} />,
    absence: <AbsenceScene absence={day.absence} />,
    payment: <PaymentScene payment={day.payment} />,
    exam: <ExamScene exam={day.exam} />,
    family: <FamilyScene family={day.family} />,
  };
  return (
    <div id="features">
      <HoursStrip label={day.label} hours={day.scenes.map(({ id, accent, time, tab }) => ({ id, accent, time, tab }))} />
      {day.scenes.map((s, i) => {
        const heading = (
          <>
            <p className="md-time">
              <Clock time={s.time} from={i ? day.scenes[i - 1].time : OPENING} /> {s.part}
            </p>
            <h2 id={`${s.id}-title`}>{s.title}</h2>
          </>
        );
        return (
          <section key={s.id} id={s.id} data-accent={s.accent} className="md-band md-scene" aria-labelledby={`${s.id}-title`}>
            {s.scene === 'close' ? (
              <div className="md-wrap md-close">
                <div className="md-close__head">
                  <div>{heading}</div>
                  <Button native href="/signup" className="md-cta">
                    {day.close.cta}
                  </Button>
                </div>
                <DayTotals totals={day.close.totals} />
                <p className="md-close__note">{day.close.note}</p>
              </div>
            ) : (
              <div className="md-wrap md-scene__grid">
                <div>
                  {heading}
                  <p className="md-scene__body">{s.body}</p>
                  {/* No prefetch: it would pull the other page's picture too, on a phone's data plan. */}
                  {s.more && (
                    <Link href={s.more.href} prefetch={false} className="md-scene__more">
                      {s.more.label}
                    </Link>
                  )}
                </div>
                {s.alt ? (
                  <div role="img" aria-label={s.alt} className="md-scene__picture">
                    {picture[s.scene]}
                  </div>
                ) : (
                  <div className="md-scene__picture">{picture[s.scene]}</div>
                )}
              </div>
            )}
          </section>
        );
      })}
    </div>
  );
}
