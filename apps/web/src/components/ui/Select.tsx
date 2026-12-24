import type { SelectHTMLAttributes } from 'react';

const FIELD = 'min-h-12 ps-4 focus-visible:outline-none focus-visible:border-focus focus-visible:shadow-[0_0_0_1px_var(--md-focus)] aria-invalid:border-warn';
const COMPACT = 'min-h-11 ps-3 focus-visible:outline-2 focus-visible:outline-focus';

/** In rtl the browser draws its own arrow flush against the edge; this one keeps the field's padding. */
export function Select({ compact, children, ...rest }: Omit<SelectHTMLAttributes<HTMLSelectElement>, 'className'> & { compact?: boolean }) {
  return (
    <span className="relative flex w-full">
      <select {...rest} className={`w-full cursor-pointer appearance-none rounded-md border border-outline bg-surface pe-10 font-ui text-[15px] text-text ${compact ? COMPACT : FIELD}`}>
        {children}
      </select>
      <svg viewBox="0 0 24 24" aria-hidden="true" className="pointer-events-none absolute inset-y-0 end-3.5 my-auto size-4 text-text-muted">
        <path d="M6 9L12 15L18 9" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
      </svg>
    </span>
  );
}
