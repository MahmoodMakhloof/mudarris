import type { HTMLAttributes } from 'react';

// Key numbers: bold, with digits of one width so columns line up. Western digits, always (phase0-rulings).
export function KeyNumber({ value, className, ...rest }: { value: number | string } & Omit<HTMLAttributes<HTMLSpanElement>, 'children'>) {
  const text = typeof value === 'number' ? value.toLocaleString('en-US') : value;
  return (
    <span {...rest} className={['md-key-number font-bold tracking-normal', className ?? ''].filter(Boolean).join(' ')}>
      {text}
    </span>
  );
}
