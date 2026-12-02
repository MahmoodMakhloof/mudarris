import Link from 'next/link';
import type { AnchorHTMLAttributes, ButtonHTMLAttributes, MouseEvent, ReactNode } from 'react';

export type ButtonKind = 'primary' | 'secondary' | 'ghost' | 'danger';

// Mirrors .md-btn / .md-btn--{secondary,ghost,danger} in docs/brand/components.html.
const KIND: Record<ButtonKind, string> = {
  primary: 'bg-gold text-on-gold border-transparent',
  secondary: 'bg-surface-inverse text-on-surface-inverse border-transparent',
  ghost: 'bg-transparent text-text border-hairline',
  danger: 'bg-warn-soft text-warn border-transparent',
};

const BASE =
  'relative inline-flex min-block-size-12 min-inline-size-16 items-center justify-center gap-2 px-5 ' +
  'rounded-md border font-ui text-[15px] leading-[1.6] font-semibold tracking-normal no-underline cursor-pointer ' +
  'transition-opacity [transition-duration:var(--md-motion-fast)] [transition-timing-function:var(--md-easing)] ' +
  'focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus ' +
  'disabled:opacity-40 disabled:cursor-not-allowed aria-busy:cursor-progress';

type Common = { kind?: ButtonKind; loading?: boolean; block?: boolean; children?: ReactNode };
type AsButton = Common & Omit<ButtonHTMLAttributes<HTMLButtonElement>, keyof Common> & { href?: undefined };
type AsLink = Common & Omit<AnchorHTMLAttributes<HTMLAnchorElement>, keyof Common | 'href'> & { href: string };

export function Button(props: AsButton | AsLink) {
  const { kind = 'primary', loading = false, block = false, children, className, ...rest } = props;
  const cls = [BASE, KIND[kind], block ? 'flex inline-size-full' : '', className ?? ''].filter(Boolean).join(' ');
  // The label stays in layout (transparent) while loading so the button keeps its width.
  const inner = (
    <>
      <span className={loading ? 'opacity-0' : 'contents'}>{children}</span>
      {loading && (
        <span
          aria-hidden="true"
          className="absolute inset-0 m-auto inline-size-[18px] block-size-[18px] animate-spin rounded-full border-2 border-current border-e-transparent"
        />
      )}
    </>
  );

  if ('href' in rest && rest.href !== undefined) {
    const { href, onClick, ...a } = rest as AsLink;
    return (
      <Link
        {...a}
        href={href}
        className={cls}
        aria-busy={loading || undefined}
        aria-disabled={loading || undefined}
        tabIndex={loading ? -1 : a.tabIndex}
        onClick={(e: MouseEvent<HTMLAnchorElement>) => {
          if (loading) return e.preventDefault();
          onClick?.(e);
        }}
      >
        {inner}
      </Link>
    );
  }

  const { type = 'button', disabled, ...b } = rest as AsButton;
  return (
    <button {...b} type={type} className={cls} disabled={disabled || loading} aria-busy={loading || undefined}>
      {inner}
    </button>
  );
}
