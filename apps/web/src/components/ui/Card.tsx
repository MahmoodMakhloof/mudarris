import type { ElementType, HTMLAttributes } from 'react';

type CardProps = HTMLAttributes<HTMLElement> & { inverse?: boolean; as?: ElementType };

// .md-card / .md-card--inverse. The inverse card is the onyx hero surface; ivory text comes from --md-on-surface-inverse.
export function Card({ inverse = false, as: Tag = 'div', className, ...rest }: CardProps) {
  const base = inverse
    ? 'md-card-inverse bg-[image:var(--md-gradient-onyx-radial)] border border-transparent rounded-xl text-on-surface-inverse p-5'
    : 'bg-surface border border-hairline rounded-card p-4 shadow-[var(--md-shadow-card)]';
  return <Tag {...rest} className={[base, className ?? ''].filter(Boolean).join(' ')} />;
}
