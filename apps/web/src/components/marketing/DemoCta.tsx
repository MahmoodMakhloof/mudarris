'use client';

import { useEffect, useState } from 'react';
import { Button } from '@/components/ui/Button';
import { SLUG_RE } from '@/lib/slug';

/**
 * The «see a teacher page» button. The demo slug is runtime config (DEMO_SLUG), so this island asks
 * /web-api/demo after hydration and renders nothing when it is unset; the rest of the home page stays static.
 */
export function DemoCta({ label, className }: { label: string; className?: string }) {
  const [slug, setSlug] = useState<string | null>(null);
  useEffect(() => {
    let live = true;
    fetch('/web-api/demo')
      .then((r) => (r.ok ? r.json() : null))
      .then((b: { slug?: unknown } | null) => {
        if (live && typeof b?.slug === 'string' && SLUG_RE.test(b.slug)) setSlug(b.slug);
      })
      .catch(() => undefined);
    return () => {
      live = false;
    };
  }, []);
  if (!slug) return null;
  return (
    <Button href={`/${slug}`} kind="ghost" className={className}>
      {label}
    </Button>
  );
}
