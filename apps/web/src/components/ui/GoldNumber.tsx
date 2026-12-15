import type { HTMLAttributes } from 'react';

// Key numbers only (gold is reserved for them). Western digits, always (phase0-rulings).
export function GoldNumber({ value, className, ...rest }: { value: number | string } & Omit<HTMLAttributes<HTMLSpanElement>, 'children'>) {
  const text = typeof value === 'number' ? value.toLocaleString('en-US') : value;
  return (
    <span {...rest} className={['md-gold-number font-display font-bold tracking-normal', className ?? ''].filter(Boolean).join(' ')}>
      {text}
    </span>
  );
}
