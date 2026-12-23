'use client';

import { useEffect, useId, useRef } from 'react';
import type { ReactNode } from 'react';

// Native <dialog> (focus trap, Esc, inert page come from the platform). We only add focus return to the opener
// and a controlled `open` prop. Mirrors .md-dialog.
/** `wide` is for a form of several fields; a question or one field reads better narrow. */
export function Dialog({ open, onClose, title, children, actions, wide = false }: { open: boolean; onClose: () => void; title: string; children?: ReactNode; actions?: ReactNode; wide?: boolean }) {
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
        // The dialog has no padding of its own (it lives on the inner wrapper), so a click whose target is the
        // <dialog> itself can only be on the backdrop.
        if (e.target === e.currentTarget) e.currentTarget.close();
      }}
      className={`m-auto p-0 bg-surface-raised text-text border border-hairline rounded-[var(--md-radius-xxl)] shadow-[var(--md-shadow-raised)] backdrop:bg-scrim ${wide ? 'w-[min(100%,560px)]' : 'w-[min(100%,360px)]'}`}
    >
      <div className="p-6">
        <h2 id={titleId} className="text-[22px] leading-[1.3] font-bold">
          {title}
        </h2>
        <div className="my-3 text-[15px] leading-[1.6] text-text-muted">{children}</div>
        {actions && <div className="flex gap-3">{actions}</div>}
      </div>
    </dialog>
  );
}
