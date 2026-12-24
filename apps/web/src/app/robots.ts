import type { MetadataRoute } from 'next';
import { siteUrl } from '@/lib/site';

export default function robots(): MetadataRoute.Robots {
  return {
    rules: [{ userAgent: '*', allow: '/', disallow: ['/dashboard', '/admin', '/web-api', '/reset-password', '/parent', '/consent'] }],
    sitemap: `${siteUrl()}/sitemap.xml`,
  };
}
