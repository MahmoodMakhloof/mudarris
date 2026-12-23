// Structured data for the marketing pages. Only what the page itself says: no ratings, and no prices (they are on the
// pricing page alone, and only when the admin shows them).
import { download } from '@/content/download';

type QA = { q: string; a: string };

export const organizationJsonLd = (base: string) => ({
  '@type': 'Organization',
  '@id': `${base}/#organization`,
  name: 'مدرِس',
  alternateName: ['مدرس', 'Mudarris'],
  url: `${base}/`,
  logo: `${base}/icon-512.png`,
});

export const websiteJsonLd = (base: string) => ({
  '@type': 'WebSite',
  '@id': `${base}/#website`,
  name: 'مدرِس',
  alternateName: ['مدرس', 'Mudarris'],
  url: `${base}/`,
  inLanguage: 'ar-EG',
  publisher: { '@id': `${base}/#organization` },
});

export const appJsonLd = (base: string, description: string) => ({
  '@type': 'SoftwareApplication',
  name: download.apps.teacher.name,
  description,
  applicationCategory: 'EducationalApplication',
  operatingSystem: 'Android',
  inLanguage: 'ar-EG',
  url: `${base}/`,
  publisher: { '@id': `${base}/#organization` },
});

export const faqJsonLd = (items: QA[]) => ({
  '@type': 'FAQPage',
  mainEntity: items.map((f) => ({ '@type': 'Question', name: f.q, acceptedAnswer: { '@type': 'Answer', text: f.a } })),
});

export const breadcrumbJsonLd = (base: string, trail: { name: string; path: string }[]) => ({
  '@type': 'BreadcrumbList',
  itemListElement: trail.map((t, i) => ({ '@type': 'ListItem', position: i + 1, name: t.name, item: `${base}${t.path}` })),
});

export const graph = (...nodes: object[]) => ({ '@context': 'https://schema.org', '@graph': nodes });
