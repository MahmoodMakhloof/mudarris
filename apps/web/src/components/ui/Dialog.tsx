'use client';

import { useEffect, useId, useRef } from 'react';
import type { ReactNode } from 'react';

// Native <dialog> (focus trap, Esc, inert page come from the platform). We only add focus return to the opener
// and a controlled `open` prop. Mirrors .md-dialog.
export function Dialog({ open, onClose, title, children, actions }: { open: boolean; onClose: () => void; title: string; children?: ReactNode; actions?: ReactNode }) {
  const ref = useRef<HTMLDialogElement>(null);
  const opener = useRef<HTMLElement | null>(null);
  const titleId = useId();
  const onCloseRef = useRef(onClose);
  useEffect(() => {
    onCloseRef.current = onClose;
  });

  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    if (open && !el.open) {
      opener.current = document.activeElement instanceof HTMLElement ? document.activeElement : null;
      el.showModal();
    } else if (!open && el.open) {
      el.close();
    }
  }, [open]);

  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const onNativeClose = () => {
      opener.current?.focus();
      opener.current = null;
      onCloseRef.current();
    };
    el.addEventListener('close', onNativeClose);
    return () => el.removeEventListener('close', onNativeClose);
  }, []);

  return (
    <dialog
      ref={ref}
      aria-labelledby={titleId}
      onClick={(e) => {
        if (e.target === e.currentTarget) e.currentTarget.close(); // backdrop click
      }}
      className="m-auto inline-size-[min(100%,360px)] p-6 bg-surface-raised text-text border border-hairline rounded-[var(--md-radius-xxl)] shadow-[var(--md-shadow-raised)] backdrop:bg-scrim"
    >
      <h2 id={titleId} className="font-display text-[22px] leading-[1.3] font-bold">
        {title}
      </h2>
      <div className="my-3 text-[15px] leading-[1.6] text-text-muted">{children}</div>
      {actions && <div className="flex gap-3">{actions}</div>}
    </dialog>
  );
}
