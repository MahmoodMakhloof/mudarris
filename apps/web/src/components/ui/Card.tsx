import type { ElementType, HTMLAttributes } from 'react';

type CardProps = HTMLAttributes<HTMLElement> & { as?: ElementType };

export function Card({ as: Tag = 'div', className, ...rest }: CardProps) {
  return <Tag {...rest} className={['bg-surface border border-hairline rounded-card p-4', className ?? ''].filter(Boolean).join(' ')} />;
}
