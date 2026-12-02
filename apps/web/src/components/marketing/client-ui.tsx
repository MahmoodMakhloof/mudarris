'use client';

// Client boundary for the Task 9 primitives that attach event handlers: `Button` with `href` hands an onClick to
// next/link, which a Server Component cannot serialise (prerender fails). Marketing pages are Server Components, so
// they import these wrappers. Remove once the primitives carry their own 'use client' (Task 9 follow-up).
import type { ComponentProps } from 'react';
import { Button as UiButton } from '@/components/ui/Button';
import { Header as UiHeader } from '@/components/ui/Header';

export function Button(props: ComponentProps<typeof UiButton>) {
  return <UiButton {...props} />;
}

export function Header() {
  return <UiHeader />;
}
