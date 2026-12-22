'use client';

import { useId, useState } from 'react';
import type { InputHTMLAttributes, ReactNode } from 'react';

const LTR_TYPES = new Set(['email', 'tel', 'url', 'password']);

/** `hint` is usually text; wrap an address in `<bdi dir="ltr">` so it keeps its order inside the rtl page. */
type FieldProps = { label: string; name: string; error?: string; hint?: ReactNode } & Omit<
  InputHTMLAttributes<HTMLInputElement>,
  'name'
>;

// Mirrors .md-field / .md-input. Latin-script inputs are dir=ltr but their text still sits on the end edge (logical).
export function Field({ label, name, error, hint, id, type = 'text', className, dir, ...rest }: FieldProps) {
  const auto = useId();
  const inputId = id ?? auto;
  const hintId = hint ? `${inputId}-hint` : undefined;
  const errorId = error ? `${inputId}-error` : undefined;
  const describedBy = [errorId, hintId, rest['aria-describedby']].filter(Boolean).join(' ') || undefined;
  const ltr = LTR_TYPES.has(type);
  // A password can be shown while typing: most sign-ins happen on a phone, where a typo is easy and invisible.
  const isPassword = type === 'password';
  const [revealed, setRevealed] = useState(false);

  const input = (
    <input
      {...rest}
      id={inputId}
      name={name}
      type={isPassword && revealed ? 'text' : type}
      dir={dir ?? (ltr ? 'ltr' : undefined)}
      aria-invalid={error ? true : undefined}
      aria-describedby={describedBy}
      className={[
        'w-full min-h-12 px-4 rounded-md border border-hairline bg-surface text-text',
        'font-ui text-[15px] tracking-normal placeholder:text-text-muted placeholder:opacity-100',
        'focus-visible:outline-none focus-visible:border-focus focus-visible:shadow-[0_0_0_1px_var(--md-focus)]',
        'aria-invalid:border-warn',
        ltr ? 'text-end' : '',
        // Room for the show/hide button, which sits on the start edge of this (ltr) input.
        isPassword ? 'ps-16' : '',
        className ?? '',
      ]
        .filter(Boolean)
        .join(' ')}
    />
  );

  return (
    <div className="flex flex-col gap-2">
      <label htmlFor={inputId} className="text-[13px] leading-[1.6] font-semibold">
        {label}
      </label>
      {isPassword ? (
        <div className="relative">
          {input}
          {/* The name is the bare verb on purpose: it must not contain the field's label, which names the input. */}
          <button
            type="button"
            aria-pressed={revealed}
            aria-controls={inputId}
            title={revealed ? 'إخفاء كلمة السر' : 'إظهار كلمة السر'}
            onClick={() => setRevealed((v) => !v)}
            className={
              'absolute inset-y-0 end-0 inline-flex min-w-14 items-center justify-center px-3 rounded-md cursor-pointer ' +
              'font-ui text-[13px] font-semibold text-text-muted ' +
              'focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-focus'
            }
          >
            {revealed ? 'إخفاء' : 'إظهار'}
          </button>
        </div>
      ) : (
        input
      )}
      {hint && (
        <span id={hintId} className="text-xs leading-normal text-text-muted">
          {hint}
        </span>
      )}
      {error && (
        <span id={errorId} role="alert" className="text-xs leading-normal text-warn">
          {error}
        </span>
      )}
    </div>
  );
}
