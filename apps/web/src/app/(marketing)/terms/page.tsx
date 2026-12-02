import { LegalDoc } from '@/components/marketing/LegalDoc';
import { terms } from '@/content/legal';
import { marketingMetadata } from '@/lib/site';

export const dynamic = 'force-static';

export const metadata = marketingMetadata({ title: terms.title, description: terms.intro, path: '/terms' });

export default function TermsPage() {
  return <LegalDoc doc={terms} />;
}
