import type { Metadata } from 'next';
import { ContactView } from './contact-view';

// Private route: see ../plans/page.tsx.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = { title: 'بيانات التواصل', robots: { index: false, follow: false } };

export default function AdminContactPage() {
  return <ContactView />;
}
