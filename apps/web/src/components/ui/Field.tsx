import { useId } from 'react';
import type { InputHTMLAttributes } from 'react';

const LTR_TYPES = new Set(['email', 'tel', 'url', 'password']);

type FieldProps = { label: string; name: string; error?: string; hint?: string } & Omit<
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

  return (
    <div className="flex flex-col gap-2">
      <label htmlFor={inputId} className="text-[13px] leading-[1.6] font-semibold">
        {label}
      </label>
      <input
        {...rest}
        id={inputId}
        name={name}
        type={type}
        dir={dir ?? (ltr ? 'ltr' : undefined)}
        aria-invalid={error ? true : undefined}
        aria-describedby={describedBy}
        className={[
          'inline-size-full min-block-size-12 px-4 rounded-md border border-hairline bg-surface text-text',
          'font-ui text-[15px] tracking-normal placeholder:text-text-muted placeholder:opacity-100',
          'focus-visible:outline-none focus-visible:border-focus focus-visible:shadow-[0_0_0_1px_var(--md-focus)]',
          'aria-invalid:border-warn',
          ltr ? 'text-end' : '',
          className ?? '',
        ]
          .filter(Boolean)
          .join(' ')}
      />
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
