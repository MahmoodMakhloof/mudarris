'use client';

import { useSyncExternalStore } from 'react';

const subscribe = () => () => {};

/**
 * False in the server HTML and while React hydrates it, true from the first client render after that.
 *
 * Used to keep submit buttons inert until the `onSubmit` handlers exist: a form submitted before hydration is a
 * native submission, which would send every field (passwords, phone numbers) in the page URL.
 */
export function useHydrated(): boolean {
  return useSyncExternalStore(
    subscribe,
    () => true,
    () => false,
  );
}
