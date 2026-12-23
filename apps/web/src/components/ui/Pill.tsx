import type { HTMLAttributes } from 'react';

/** `ok`, `caution` and `warn` are states and carry a dot; `primary` and `soft` are labels. */
export type PillTone = 'neutral' | 'ok' | 'caution' | 'warn' | 'info' | 'soft' | 'primary' | 'inverse';

const DOT = "before:me-1.5 before:inline-block before:size-[7px] before:rounded-pill before:align-middle before:content-['']";
const TONE: Record<PillTone, string> = {
  neutral: 'bg-surface-sunken text-text',
  ok: `bg-ok-soft text-ok before:bg-ok ${DOT}`,
  caution: `bg-caution-soft text-caution before:bg-caution-fill ${DOT}`,
  warn: `bg-warn-soft text-warn before:bg-warn-fill ${DOT}`,
  info: 'bg-info-soft text-info',
  soft: 'bg-primary-soft text-primary-text',
  primary: 'bg-primary text-on-primary',
  inverse: 'bg-surface-inverse text-on-surface-inverse',
};

export function Pill({ tone = 'neutral', className, ...rest }: HTMLAttributes<HTMLSpanElement> & { tone?: PillTone }) {
  return (
    <span
      {...rest}
      className={[
        'inline-block px-[9px] py-1 rounded-sm text-[12px] leading-[1.4] font-semibold tracking-normal whitespace-nowrap',
        TONE[tone],
        className ?? '',
      ]
        .filter(Boolean)
        .join(' ')}
    />
  );
}
