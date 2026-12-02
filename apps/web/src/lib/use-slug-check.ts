'use client';

// Slug availability check shared by /signup and the dashboard editor (GET /public/slug-available).
import { useCallback, useEffect, useRef, useState } from 'react';
import { isRateLimited } from '@/components/auth/AuthUi';
import { clientFetch } from '@/lib/api';
import { SLUG_RE } from '@/lib/slug';

/** Debounce for GET /public/slug-available (30/min per IP): typing pauses only, results cached per slug. */
const SLUG_DEBOUNCE_MS = 400;
/** After a 429 from the check, stop asking for a minute (the submit still validates server-side). */
const SLUG_BACKOFF_MS = 60_000;

export type SlugReason = 'invalid' | 'reserved' | 'taken';
export type SlugCheck = { kind: 'available' } | { kind: 'unavailable'; reason: SlugReason } | { kind: 'unknown' };

export const SLUG_REASON: Record<SlugReason, string> = {
  taken: 'مستخدم',
  reserved: 'محجوز',
  invalid: 'حروف إنجليزي صغيرة وأرقام وشرطة بس',
};

export function useSlugCheck(slug: string) {
  const cache = useRef(new Map<string, SlugCheck>());
  const pausedUntil = useRef(0);
  const [result, setResult] = useState<{ slug: string; check: SlugCheck } | null>(null);

  useEffect(() => {
    if (!slug) return;
    const ctl = new AbortController();
    const timer = setTimeout(async () => {
      const cached = cache.current.get(slug);
      if (cached) return setResult({ slug, check: cached });
      if (!SLUG_RE.test(slug)) return setResult({ slug, check: { kind: 'unavailable', reason: 'invalid' } });
      if (Date.now() < pausedUntil.current) return setResult({ slug, check: { kind: 'unknown' } });
      try {
        const r = await clientFetch<{ available: boolean; reason: SlugReason | null }>(
          `/public/slug-available?slug=${encodeURIComponent(slug)}`,
          { signal: ctl.signal },
        );
        const check: SlugCheck = r.available ? { kind: 'available' } : { kind: 'unavailable', reason: r.reason ?? 'invalid' };
        cache.current.set(slug, check);
        setResult({ slug, check });
      } catch (e) {
        if (ctl.signal.aborted) return;
        if (isRateLimited(e)) pausedUntil.current = Date.now() + SLUG_BACKOFF_MS;
        setResult({ slug, check: { kind: 'unknown' } });
      }
    }, SLUG_DEBOUNCE_MS);
    return () => {
      clearTimeout(timer);
      ctl.abort();
    };
  }, [slug]);

  const markTaken = useCallback((s: string) => {
    const check: SlugCheck = { kind: 'unavailable', reason: 'taken' };
    cache.current.set(s, check);
    setResult({ slug: s, check });
  }, []);

  // Derived: a result only counts for the slug currently typed.
  const state: SlugCheck | 'idle' | 'checking' = !slug ? 'idle' : result?.slug === slug ? result.check : 'checking';
  return { state, markTaken };
}
