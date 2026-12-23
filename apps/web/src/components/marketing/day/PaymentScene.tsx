'use client';

import type { HomeContent } from '@/content/home';
import { Icon } from '../Icons';
import { useLoop, useMotion, useOnScreen, useProgress } from './motion';

// What is owed, the payment going in, and the settled invoice.
const STEPS = [1500, 850, 2600] as const;

/** 6:10. The rest of an invoice is paid: the bar fills and the amount left runs down to nothing. */
export function PaymentScene({ payment: t }: { payment: HomeContent['day']['payment'] }) {
  const motion = useMotion();
  const [ref, on] = useOnScreen<HTMLDivElement>(0.35);
  const step = useLoop(motion && on, STEPS)?.step ?? 0;
  const going = useProgress(step === 1, STEPS[1]);
  const share = step === 2 ? 1 : going;
  const rest = Math.round((t.total - t.paid) * (1 - share));
  return (
    <div ref={ref} className="md-pay md-paper" data-step={step}>
      <p className="md-pay__who">
        <b>{t.name}</b>
        <span>{t.invoice}</span>
      </p>
      <p className="md-pay__left">
        {rest}
        <small>{step === 2 ? t.settled : t.left}</small>
      </p>
      <div className="md-pay__bar">
        <span style={{ flexGrow: step ? t.total : t.paid }} />
        <span style={{ flexGrow: step ? 0 : t.total - t.paid }} />
      </div>
      <p className="md-pay__key">
        <span>
          {t.paidLabel} <b>{t.total - rest}</b> {t.currency}
        </span>
        <span>
          {t.leftLabel} <b>{rest}</b> {t.currency}
        </span>
      </p>
      <ul className="md-pay__ways">
        {t.ways.map((w) => (
          <li key={w.label}>
            <Icon name={w.icon} />
            {w.label}
          </li>
        ))}
      </ul>
      <p className="md-pay__go">{step ? t.collected : t.collect}</p>
    </div>
  );
}
