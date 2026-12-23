import type { Metadata, Viewport } from 'next';
import { tokens } from '@mudarris/tokens';
import type { Accent } from '@/content/home';

export const DEFAULT_SITE_URL = 'https://mudarris.online';
export const OG_DEFAULT = '/og-default-1200x630.png';

/** Public origin without a trailing slash (SITE_URL env, read at build/request time). */
export function siteUrl(): string {
  return (process.env.SITE_URL || DEFAULT_SITE_URL).replace(/\/+$/, '');
}

/** Shared metadata for a statically rendered marketing page. `share` names its picture in public/share (scripts/share-images.mjs). */
export function marketingMetadata({
  title,
  description,
  path,
  absoluteTitle = false,
  share,
}: {
  title: string;
  description: string;
  path: string;
  absoluteTitle?: boolean;
  share?: string;
}): Metadata {
  const image = share ? { url: `/share/${share}.jpg`, width: 1200, height: 630, alt: title } : { url: OG_DEFAULT, width: 1200, height: 630, alt: 'مدرِس' };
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
      images: [image],
    },
    twitter: { card: 'summary_large_image', images: [image] },
  };
}

/** The browser's own bar takes the colour of the page's top band (SitePage `accent`). */
export function bandViewport(accent: Accent): Viewport {
  const color = accent === 'amber' ? tokens.color.light.cautionFill : accent === 'ink' ? tokens.brand.ink : tokens.teacherAccents[accent].color;
  return { themeColor: color };
}
