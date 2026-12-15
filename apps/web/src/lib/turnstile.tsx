'use client';

import Script from 'next/script';
import { useEffect, useImperativeHandle, useRef, useState, type Ref } from 'react';

// Cloudflare Turnstile, explicit rendering. Only the pages that render this component load the script
// (/signup now, /<slug>/register in Task 13); their CSP adds challenges.cloudflare.com. Never on /reset-password.
export const TURNSTILE_SRC = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';

type RenderOptions = {
  sitekey: string;
  language: string;
  theme: 'auto' | 'light' | 'dark';
  callback: (token: string) => void;
  'expired-callback': () => void;
  'error-callback'?: () => void;
};

type TurnstileApi = {
  render: (el: HTMLElement, opts: RenderOptions) => string;
  reset: (id: string) => void;
  remove: (id: string) => void;
};

declare global {
  interface Window {
    turnstile?: TurnstileApi;
  }
}

export type TurnstileHandle = { reset: () => void };

/** No widget within this long (script blocked, offline, CSP left over from a soft navigation): say so. */
export const TURNSTILE_LOAD_TIMEOUT_MS = 10_000;
const FAILED = 'التحقق ما اتحملش. حدّث الصفحة.';

type Props = {
  siteKey: string;
  onToken: (token: string) => void;
  onExpire: () => void;
  ref?: Ref<TurnstileHandle>;
  /** Test seam; defaults to a full document reload. */
  onReload?: () => void;
};

/** Renders nothing when `siteKey` is empty (dev / e2e): the form then omits `turnstileToken`. */
export function Turnstile({ siteKey, onToken, onExpire, ref, onReload }: Props) {
  const box = useRef<HTMLDivElement>(null);
  const widget = useRef<string | null>(null);
  const cbs = useRef({ onToken, onExpire });
  const [loaded, setLoaded] = useState(false);
  const [rendered, setRendered] = useState(false);
  const [failed, setFailed] = useState(false);

  // Never wait forever: if no widget rendered within the timeout, show the failure with a reload button.
  useEffect(() => {
    if (!siteKey || rendered) return;
    const t = setTimeout(() => setFailed(true), TURNSTILE_LOAD_TIMEOUT_MS);
    return () => clearTimeout(t);
  }, [siteKey, rendered]);

  useEffect(() => {
    cbs.current = { onToken, onExpire };
  }, [onToken, onExpire]);

  useImperativeHandle(
    ref,
    () => ({
      reset() {
        if (widget.current && window.turnstile) window.turnstile.reset(widget.current);
      },
    }),
    [],
  );

  useEffect(() => {
    const api = window.turnstile;
    if (!siteKey || !loaded || !api || !box.current) return;
    const id = api.render(box.current, {
      sitekey: siteKey,
      language: 'ar',
      theme: 'auto',
      callback: (t) => cbs.current.onToken(t),
      'expired-callback': () => cbs.current.onExpire(),
      'error-callback': () => {
        // The widget's token (if any) is unusable; start a fresh challenge.
        cbs.current.onExpire();
        if (widget.current) window.turnstile?.reset(widget.current);
      },
    });
    widget.current = id;
    // Rendering into the DOM is a one-off side effect of the external widget; record that it happened.
    setRendered(true);
    setFailed(false);
    return () => {
      widget.current = null;
      window.turnstile?.remove(id);
    };
  }, [siteKey, loaded]);

  if (!siteKey) return null;
  return (
    <>
      {/* onReady also fires when the script is already loaded (client-side navigation back to the page). */}
      <Script
        src={TURNSTILE_SRC}
        strategy="afterInteractive"
        onReady={() => setLoaded(true)}
        onError={() => setFailed(true)}
      />
      <div ref={box} className={failed ? 'hidden' : 'min-h-[65px]'} />
      {failed && (
        <div role="alert" className="flex flex-wrap items-center justify-between gap-3 rounded-md bg-warn-soft px-4 py-3 text-[14px] text-warn">
          <span>{FAILED}</span>
          <button
            type="button"
            className="min-h-11 font-semibold underline underline-offset-4"
            onClick={() => (onReload ? onReload() : window.location.reload())}
          >
            حدّث الصفحة
          </button>
        </div>
      )}
    </>
  );
}
