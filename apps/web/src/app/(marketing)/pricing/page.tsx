import { PricingView } from '@/components/marketing/PricingView';
import { SitePage } from '@/components/marketing/SitePage';
import { pricing } from '@/content/pricing';
import { bandViewport, marketingMetadata } from '@/lib/site';

export const dynamic = 'force-static';

export const metadata = marketingMetadata({ title: 'الأسعار', description: pricing.published && pricing.plans.length > 0 ? pricing.lead : pricing.leadSoon, path: '/pricing' });
export const viewport = bandViewport('green');

export default function PricingPage() {
  return (
    <SitePage accent="green">
      <PricingView pricing={pricing} />
    </SitePage>
  );
}
