import type { Metadata } from 'next';

export const DEFAULT_SITE_URL = 'https://mudarris.online';
export const OG_DEFAULT = '/og-default-1200x630.png';

/** Public origin without a trailing slash (SITE_URL env, read at build/request time). */
export function siteUrl(): string {
  return (process.env.SITE_URL || DEFAULT_SITE_URL).replace(/\/+$/, '');
}

/** Shared metadata for a statically rendered marketing page. */
export function marketingMetadata({ title, description, path, absoluteTitle = false }: { title: string; description: string; path: string; absoluteTitle?: boolean }): Metadata {
  return {
    title: absoluteTitle ? { absolute: title } : title,
    description,
    alternates: { canonical: path },
    openGraph: {
      title,
      description,
      url: path,
      siteName: 'مدرِس',
      locale: 'ar_EG',
      type: 'website',
      images: [OG_DEFAULT],
    },
  };
}
