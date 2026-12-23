'use client';

import Link from 'next/link';
import type { AnchorHTMLAttributes, ButtonHTMLAttributes, MouseEvent, ReactNode } from 'react';
import { useHydrated } from '@/lib/use-hydrated';

export type ButtonKind = 'primary' | 'secondary' | 'ghost' | 'danger' | 'accent';

// The same weights as MdButton in packages/mudarris_design.
const KIND: Record<ButtonKind, string> = {
  primary: 'bg-primary text-on-primary border-transparent hover:bg-[color-mix(in_srgb,var(--md-primary)_90%,var(--md-text))]',
  secondary: 'bg-primary-soft text-primary-text border-transparent',
  ghost: 'bg-surface text-text border-outline hover:bg-surface-sunken',
  danger: 'bg-warn-soft text-warn border-transparent',
  /** The teacher accent; only inside `/<slug>` (data-accent). */
  accent: 'bg-accent text-on-accent border-transparent',
};

const BASE =
  'relative inline-flex min-h-12 min-w-16 items-center justify-center gap-2 px-5 ' +
  'rounded-md border font-ui text-[15px] leading-[1.6] font-semibold tracking-normal no-underline cursor-pointer ' +
  'transition-colors [transition-duration:var(--md-motion-fast)] [transition-timing-function:var(--md-easing)] ' +
  'focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus ' +
  'disabled:opacity-40 disabled:cursor-not-allowed aria-busy:cursor-progress';

// A submit button waiting for hydration is disabled but must not look disabled (it is ready within a moment).
const HYDRATING = 'data-[hydrating]:opacity-100! data-[hydrating]:cursor-progress!';

type Common = { kind?: ButtonKind; loading?: boolean; block?: boolean; children?: ReactNode };
type AsButton = Common & Omit<ButtonHTMLAttributes<HTMLButtonElement>, keyof Common> & { href?: undefined };
type AsLink = Common &
  Omit<AnchorHTMLAttributes<HTMLAnchorElement>, keyof Common | 'href'> & {
    href: string;
    /**
     * A plain <a> (full document navigation) instead of next/link. Required for links into pages with their own
     * CSP (/signup, /<slug>/register): a soft navigation keeps the previous page's CSP, which blocks Turnstile
     * (ruling P5-CSP-NAV).
     */
    native?: boolean;
  };

export function Button(props: AsButton | AsLink) {
  const { kind = 'primary', loading = false, block = false, children, className, ...rest } = props;
  const hydrated = useHydrated();
  const cls = [BASE, HYDRATING, KIND[kind], block ? 'flex w-full' : '', className ?? ''].filter(Boolean).join(' ');
  // The label stays in layout (transparent) while loading so the button keeps its width.
  const inner = (
    <>
      <span className={loading ? 'opacity-0' : 'contents'}>{children}</span>
      {loading && (
        <span
          aria-hidden="true"
          className="absolute inset-0 m-auto size-[18px] animate-spin motion-reduce:animate-none rounded-full border-2 border-current border-e-transparent"
        />
      )}
    </>
  );

  if ('href' in rest && rest.href !== undefined) {
    const { href, onClick, native, ...a } = rest as AsLink;
    const props = {
      ...a,
      href,
      className: cls,
      tabIndex: loading ? -1 : a.tabIndex,
      onClick: (e: MouseEvent<HTMLAnchorElement>) => {
        if (loading) return e.preventDefault();
        onClick?.(e);
      },
    };
    return native ? (
      <a {...props} aria-busy={loading || undefined} aria-disabled={loading || undefined}>
        {inner}
      </a>
    ) : (
      <Link {...props} aria-busy={loading || undefined} aria-disabled={loading || undefined}>
        {inner}
      </Link>
    );
  }

  const { type = 'button', disabled, ...b } = rest as AsButton;
  // Until React has hydrated there is no onSubmit handler: a click (or Enter) would be a native form submission,
  // which puts every field, passwords included, in the page URL. A disabled default button blocks both.
  const hydrating = type === 'submit' && !hydrated;
  return (
    <button
      {...b}
      type={type}
      className={cls}
      disabled={disabled || loading || hydrating}
      data-hydrating={hydrating || undefined}
      aria-busy={loading || undefined}
    >
      {inner}
    </button>
  );
}
