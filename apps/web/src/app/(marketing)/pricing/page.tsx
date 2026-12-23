import type { Metadata } from 'next';
import { connection } from 'next/server';
import { PricingView } from '@/components/marketing/PricingView';
import { SitePage } from '@/components/marketing/SitePage';
import { pricing } from '@/content/pricing';
import { bandViewport, marketingMetadata } from '@/lib/site';
import { sitePricing } from '@/lib/site-pricing';

// Rendered per request (connection()), as in sitemap.ts: the build has no API, and a page baked without one would say
// «الأسعار هتتعلن قريب» after every deploy. The API answer itself is cached, and dropped when an admin saves a plan.
export async function generateMetadata(): Promise<Metadata> {
  await connection();
  const data = await sitePricing();
  const live = data === null || (data.published && data.plans.length > 0);
  return marketingMetadata({ title: 'الأسعار', description: live ? pricing.lead : pricing.leadSoon, path: '/pricing' });
}
export const viewport = bandViewport('green');

export default async function PricingPage() {
  await connection();
  return (
    <SitePage accent="green">
      <PricingView data={await sitePricing()} />
    </SitePage>
  );
}
