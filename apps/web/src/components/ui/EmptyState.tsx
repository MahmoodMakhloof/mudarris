import type { ReactNode } from 'react';
import { Logo } from './Logo';

export function EmptyState({ title, body, action }: { title: string; body?: string; action?: ReactNode }) {
  return (
    <div className="flex flex-col items-center text-center gap-2 px-4 py-8">
      <Logo variant="icon" size={64} className="mb-3" />
      <h3 className="font-display text-base leading-[1.4] font-bold">{title}</h3>
      {body && <p className="text-[15px] leading-[1.6] text-text-muted">{body}</p>}
      {action && <div className="mt-3">{action}</div>}
    </div>
  );
}
