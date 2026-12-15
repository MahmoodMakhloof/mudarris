import { LegalDoc } from '@/components/marketing/LegalDoc';
import { privacy } from '@/content/legal';
import { marketingMetadata } from '@/lib/site';

export const dynamic = 'force-static';

export const metadata = marketingMetadata({ title: privacy.title, description: privacy.intro, path: '/privacy' });

export default function PrivacyPage() {
  return <LegalDoc doc={privacy} />;
}
