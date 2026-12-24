import type { Metadata } from 'next';
import { ConsentView } from './consent-view';

// Private route: see ../plans/page.tsx.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = { title: 'موافقة ولي الأمر', robots: { index: false, follow: false } };

export default function AdminConsentPage() {
  return <ConsentView />;
}
