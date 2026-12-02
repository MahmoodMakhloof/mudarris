import type { HTMLAttributes } from 'react';

export type PillTone = 'neutral' | 'ok' | 'warn' | 'gold' | 'goldOutline' | 'inverse';

const TONE: Record<PillTone, string> = {
  neutral: 'bg-hairline text-text',
  ok: 'bg-ok-soft text-ok',
  warn: 'bg-warn-soft text-warn',
  gold: 'bg-[image:var(--md-gradient-champagne)] text-on-gold font-semibold',
  goldOutline: 'bg-transparent border-gold text-gold-text',
  inverse: 'bg-surface-inverse text-on-surface-inverse font-semibold',
};

export function Pill({ tone = 'neutral', className, ...rest }: HTMLAttributes<HTMLSpanElement> & { tone?: PillTone }) {
  return (
    <span
      {...rest}
      className={[
        'inline-block px-[10px] py-[3px] rounded-pill border border-transparent text-[11px] leading-[1.4] font-medium tracking-normal whitespace-nowrap',
        TONE[tone],
        className ?? '',
      ]
        .filter(Boolean)
        .join(' ')}
    />
  );
}
