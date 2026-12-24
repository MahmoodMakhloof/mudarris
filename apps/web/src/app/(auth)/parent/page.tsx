import type { Metadata } from 'next';
import { ParentWelcome } from './parent-welcome';

// Where the link in a teacher's WhatsApp message leads: /parent#<code>. The code rides in the fragment, so no server and no
// log ever sees it in an address; headers as on /reset-password (security-headers.ts).
export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'متابعة ولي الأمر',
  description: 'الحضور والواجب والدرجات والمصاريف، أول بأول من مدرس ابنك.',
  robots: { index: false, follow: false },
};

export default function ParentPage() {
  return <ParentWelcome />;
}
