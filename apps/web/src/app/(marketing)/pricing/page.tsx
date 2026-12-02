import { PricingView } from '@/components/marketing/PricingView';
import { pricing } from '@/content/pricing';
import { marketingMetadata } from '@/lib/site';

export const dynamic = 'force-static';

export const metadata = marketingMetadata({ title: 'الأسعار', description: pricing.lead, path: '/pricing' });

export default function PricingPage() {
  return <PricingView pricing={pricing} />;
}
