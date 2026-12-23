'use client';

import { useEffect, type RefObject } from 'react';

/** What a form already holds when React takes it over. */
export type Prefilled = {
  /** The current text of the control named `name` ('' when the form has none). */
  text(name: string): string;
  /** Whether the checkbox named `name` is ticked. */
  checked(name: string): boolean;
};

/**
 * A server-rendered form can be filled before its scripts arrive: a slow phone, a password manager, or the
 * browser putting the fields back after "back". React knows nothing of that: on submit it reports the fields
 * as empty, and on its next render it clears them. So once, right after hydration, `adopt` is handed what the
 * form holds and puts it into state.
 *
 * Only for forms that are in the server HTML. A form that appears after a client-side fetch has nothing to adopt.
 */
export function useAdoptPrefilled(form: RefObject<HTMLFormElement | null>, adopt: (now: Prefilled) => void): void {
  useEffect(() => {
    const el = form.current;
    if (!el) return;
    const control = (name: string) => el.elements.namedItem(name);
    adopt({
      text: (name) => {
        const c = control(name);
        return c instanceof HTMLInputElement || c instanceof HTMLTextAreaElement || c instanceof HTMLSelectElement ? c.value : '';
      },
      checked: (name) => {
        const c = control(name);
        return c instanceof HTMLInputElement && c.checked;
      },
    });
    // Once, on mount: `adopt` only calls state setters, and a later run would overwrite what is being typed.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);
}
