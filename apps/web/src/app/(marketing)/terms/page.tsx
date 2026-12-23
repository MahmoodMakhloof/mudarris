import { LegalDoc } from '@/components/marketing/LegalDoc';
import { SitePage } from '@/components/marketing/SitePage';
import { terms } from '@/content/legal';
import { marketingMetadata } from '@/lib/site';

export const dynamic = 'force-static';

export const metadata = marketingMetadata({ title: terms.title, description: terms.intro, path: '/terms' });

export default function TermsPage() {
  return (
    <SitePage>
      <LegalDoc doc={terms} />
    </SitePage>
  );
}
