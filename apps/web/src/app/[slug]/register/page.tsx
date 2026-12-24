import type { Metadata } from 'next';
import Link from 'next/link';
import { contacts, waNumber } from '@/components/teacher-page/TeacherPageView';
import { willContact } from '@/lib/page-model';
import { loadPublicPage, teacherName, type PublicPage } from '@/lib/public-page';
import { RegisterForm } from './register-form';

// TURNSTILE_SITE_KEY is read at request time (one image for every environment); empty means no widget (dev/e2e).
// Reached by full document navigation only (P5-CSP-NAV): this route's CSP adds challenges.cloudflare.com.
export const dynamic = 'force-dynamic';

type Props = { params: Promise<{ slug: string }> };

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const page = await loadPublicPage((await params).slug, '/register');
  return {
    title: `التسجيل مع ${teacherName(page)}`,
    description: `استمارة التسجيل في مجموعات ${teacherName(page)}.`,
    alternates: { canonical: `/${page.slug}/register` },
    robots: { index: false, follow: true },
  };
}

/** «التسجيل مقفول» with the teacher's contacts (registration off, tenant suspended, or the form route 404s). */
function Closed({ page }: { page: PublicPage }) {
  const links = contacts(page);
  return (
    <div className="flex flex-col gap-4">
      <h2 className="text-[22px] leading-[1.4] font-bold">التسجيل مقفول دلوقتي</h2>
      <p className="text-[15px] leading-[1.8] text-text-muted">
        {links.length > 0 ? `تقدر تتواصل مع ${teacherName(page)} مباشرة:` : 'جرّب تاني بعدين.'}
      </p>
      {links.length > 0 && (
        <div className="md-tp-contacts">
          {links.map((c) => (
            <a key={c.key} href={c.href} className="md-tp-contact" {...(c.external ? { rel: 'noopener', target: '_blank' } : {})}>
              <span className="md-tp-tile">{c.icon}</span>
              {c.label}
            </a>
          ))}
        </div>
      )}
    </div>
  );
}

export default async function RegisterPage({ params }: Props) {
  const page = await loadPublicPage((await params).slug, '/register');
  const name = teacherName(page);
  const closed = <Closed page={page} />;
  return (
    <main data-accent={page.accent} className="md-tp bg-bg text-text">
      <header className="md-tp-top md-tp-top--form">
        <div className="md-tp-form">
          <Link href={`/${page.slug}`}>صفحة {name}</Link>
          <h1>التسجيل مع {name}</h1>
          <p className="md-tp-slogan">املا البيانات و{willContact(page.gender)} المجموعة والميعاد.</p>
        </div>
      </header>
      <div className="md-tp-form">
        <div className="md-tp-card">
          {page.registrationOpen ? (
            <RegisterForm slug={page.slug} siteKey={process.env.TURNSTILE_SITE_KEY ?? ''} teacher={{ name, gender: page.gender, whatsapp: page.contactPhone ? waNumber(page.contactPhone) : null }} closed={closed} />
          ) : (
            closed
          )}
        </div>
      </div>
    </main>
  );
}
