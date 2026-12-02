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

type Props = {
  siteKey: string;
  onToken: (token: string) => void;
  onExpire: () => void;
  ref?: Ref<TurnstileHandle>;
};

/** Renders nothing when `siteKey` is empty (dev / e2e): the form then omits `turnstileToken`. */
export function Turnstile({ siteKey, onToken, onExpire, ref }: Props) {
  const box = useRef<HTMLDivElement>(null);
  const widget = useRef<string | null>(null);
  const cbs = useRef({ onToken, onExpire });
  const [loaded, setLoaded] = useState(false);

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
      'error-callback': () => cbs.current.onExpire(),
    });
    widget.current = id;
    return () => {
      widget.current = null;
      window.turnstile?.remove(id);
    };
  }, [siteKey, loaded]);

  if (!siteKey) return null;
  return (
    <>
      {/* onReady also fires when the script is already loaded (client-side navigation back to the page). */}
      <Script src={TURNSTILE_SRC} strategy="afterInteractive" onReady={() => setLoaded(true)} />
      <div ref={box} className="min-h-[65px]" />
    </>
  );
}
