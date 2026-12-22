import type { Metadata } from 'next';
import Link from 'next/link';
import { contacts } from '@/components/teacher-page/TeacherPageView';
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
    title: `التسجيل — ${teacherName(page)}`,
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
      <h2 className="font-display text-[22px] leading-[1.4] font-bold">التسجيل مقفول دلوقتي</h2>
      <p className="text-[15px] leading-[1.8] text-text-muted">
        {links.length > 0 ? `تقدر تتواصل مع ${teacherName(page)} مباشرة:` : 'جرّب تاني بعدين.'}
      </p>
      {links.length > 0 && (
        <div className="md-tp-contacts">
          {links.map((c) => (
            <a key={c.key} href={c.href} className="md-tp-contact" {...(c.external ? { rel: 'noopener', target: '_blank' } : {})}>
              <span className="md-tp-contact__ico">{c.icon}</span>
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
    <main data-accent={page.accent} className="md-tp flex min-h-dvh flex-col items-center bg-bg px-4 py-10 text-text md:py-16">
      <div className="w-full max-w-lg">
        <div className="mb-6 flex flex-col gap-2">
          <Link href={`/${page.slug}`} className="inline-flex min-h-11 items-center text-[14px] font-semibold text-text-muted underline underline-offset-4">
            صفحة {name}
          </Link>
          <h1 className="font-display text-[28px] leading-[1.3] font-bold">التسجيل مع {name}</h1>
          <p className="text-[15px] leading-[1.8] text-text-muted">املا البيانات و{willContact(page.gender)} المجموعة والميعاد.</p>
        </div>
        <div className="md-tp-card">
          {page.registrationOpen ? (
            <RegisterForm slug={page.slug} siteKey={process.env.TURNSTILE_SITE_KEY ?? ''} teacher={{ name, gender: page.gender }} closed={closed} />
          ) : (
            closed
          )}
        </div>
      </div>
    </main>
  );
}
