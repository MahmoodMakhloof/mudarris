// Server-side loader for the public teacher page (`/<slug>`, `/<slug>/register`, `/og/<slug>`).
// Client code imports only the types from here (`import type`).
import 'server-only';
import { notFound, permanentRedirect } from 'next/navigation';
import { cache } from 'react';
import { ApiError, serverGet } from './api-server';
import { teacherName, teacherNoun, safeHttpUrl, type Accent, type PublicMoved, type PublicPage, type PublicResult, type PublicScheduleGroup, type PublicSlot } from './page-model';
import { SLUG_RE } from './slug';

export { SLUG_RE, teacherName, safeHttpUrl };

export type { Accent, PublicSlot, PublicScheduleGroup, PublicPage, PublicMoved, PublicResult };

export const teacherTag = (slug: string) => `teacher:${slug}`;

/** One API read per slug: 60 s ISR data cache, tagged for on-demand revalidation (Task 14). */
export async function fetchPublicPage(slug: string): Promise<PublicResult | null> {
  try {
    return await serverGet<PublicResult>('/public/t/' + encodeURIComponent(slug), { revalidate: 60, tags: [teacherTag(slug)] });
  } catch (e) {
    if (e instanceof ApiError && e.status === 404) return null;
    throw e;
  }
}

/**
 * The page for `slug`, or a navigation exit:
 * - uppercase -> 308 to the lowercase slug (no API call);
 * - not matching the slug rule (Arabic, percent-encoded, too long…) -> 404, never a 500;
 * - an old slug (`moved`) -> 308 to the new one, built only from the API's slug after re-validating it;
 * - API 404 -> 404. Other API failures propagate (ISR keeps serving the last good copy).
 * `suffix` keeps the sub-page on redirects (`/Mr-Sami/register` -> `/mr-sami/register`).
 */
export const loadPublicPage = cache(async (slug: string, suffix: '' | '/register' = ''): Promise<PublicPage> => {
  const lower = slug.toLowerCase();
  if (!SLUG_RE.test(lower)) notFound();
  if (slug !== lower) permanentRedirect('/' + lower + suffix);
  const res = await fetchPublicPage(lower);
  if (!res) notFound();
  if (res.kind === 'moved') {
    if (typeof res.slug !== 'string' || !SLUG_RE.test(res.slug) || res.slug === lower) notFound();
    permanentRedirect('/' + res.slug + suffix);
  }
  if (res.kind !== 'page') notFound();
  return res;
});

export function teacherJsonLd(p: PublicPage, base: string): Record<string, unknown> {
  return {
    '@context': 'https://schema.org',
    '@type': 'Person',
    name: teacherName(p),
    ...(p.subjects[0] ? { jobTitle: `${teacherNoun(p.gender)} ${p.subjects[0]}` } : {}),
    url: `${base}/${p.slug}`,
    ...(p.logoUrl ? { image: `${base}${p.logoUrl}` } : {}),
    sameAs: p.links.map((l) => safeHttpUrl(l.url)).filter((u): u is string => u !== null),
  };
}

/**
 * JSON for an inline `<script type="application/ld+json">` (preflight C13). Teacher-controlled text goes in, so `<`,
 * `>` and `&` become \u escapes (no `</script>` or `<!--` can form) and U+2028/U+2029 are escaped too. Still valid JSON.
 */
export function serializeJsonLd(value: unknown): string {
  return JSON.stringify(value)
    .replace(/</g, '\\u003c')
    .replace(/>/g, '\\u003e')
    .replace(/&/g, '\\u0026')
    .replace(/\u2028/g, '\\u2028')
    .replace(/\u2029/g, '\\u2029');
}
