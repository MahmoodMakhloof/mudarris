import type { MetadataRoute } from 'next';
import { connection } from 'next/server';
import { featurePages } from '@/content/features';
import { serverGet } from '@/lib/api-server';
import { siteUrl } from '@/lib/site';

const STATIC_PATHS = ['/', ...featurePages.map((f) => `/features/${f.slug}`), '/pricing', '/download', '/contact', '/privacy', '/terms'];
const SLUG = /^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$/;

type SitemapResponse = { pages: { slug: string; updatedAt: string }[] };

// Rendered per request (connection()), so an API outage at build time or once at runtime is never baked in. The API
// read itself is data-cached for an hour (Next caches only 200s), on top of the API's own 10-minute memo, so the
// API's 10/min/IP limit is never approached. While the API is down Next keeps answering from the last good copy
// of that read (checked on 16.4 with the API stopped), so the teacher pages stay listed; only a cold cache during
// an outage (a fresh deploy) falls through to the catch below.
export default async function sitemap(): Promise<MetadataRoute.Sitemap> {
  await connection();
  const base = siteUrl();
  const entries: MetadataRoute.Sitemap = STATIC_PATHS.map((p) => ({
    url: p === '/' ? `${base}/` : `${base}${p}`,
    changeFrequency: 'weekly',
    priority: p === '/' ? 1 : 0.6,
  }));
  try {
    const { pages } = await serverGet<SitemapResponse>('/public/sitemap', { revalidate: 3600 });
    for (const p of pages ?? []) {
      if (typeof p?.slug !== 'string' || !SLUG.test(p.slug)) continue;
      entries.push({ url: `${base}/${p.slug}`, lastModified: p.updatedAt, changeFrequency: 'weekly', priority: 0.8 });
    }
  } catch {
    // API unreachable: serve the marketing URLs only; the next request retries.
  }
  return entries;
}
