import Link from 'next/link';
import { featurePages } from '@/content/features';
import { Logo } from './Logo';

// Everything the header hides on a phone is reachable from here.
const GROUPS = [
  { title: 'المميزات', links: featurePages.map((f) => ({ href: `/features/${f.slug}`, label: f.title })) },
  {
    title: 'مدرِس',
    links: [
      { href: '/pricing', label: 'الأسعار' },
      { href: '/download', label: 'التطبيقات' },
      { href: '/login', label: 'دخول' },
    ],
  },
  {
    title: 'قانوني',
    links: [
      { href: '/privacy', label: 'الخصوصية' },
      { href: '/terms', label: 'الشروط' },
    ],
  },
];

export function Footer({ year = new Date().getFullYear() }: { year?: number }) {
  return (
    <footer className="border-t border-hairline bg-bg text-[14px] text-text-muted">
      <div className="mx-auto grid max-w-6xl gap-8 px-4 py-12 sm:grid-cols-2 sm:px-6 lg:grid-cols-[1.4fr_1.6fr_1fr_1fr]">
        <div>
          <Logo variant="lockup" size={36} />
          <p className="mt-4 max-w-[30ch] leading-[1.8]">إدارة الدروس والحضور والحسابات، ومتابعة ولي الأمر.</p>
        </div>
        {GROUPS.map((g) => (
          <nav key={g.title} aria-label={g.title}>
            <h2 className="text-[14px] font-bold text-text">{g.title}</h2>
            <ul className="mt-1">
              {g.links.map((l) => (
                <li key={l.href}>
                  <Link href={l.href} className="inline-flex min-h-11 items-center hover:text-text">
                    {l.label}
                  </Link>
                </li>
              ))}
            </ul>
          </nav>
        ))}
      </div>
      <p className="mx-auto max-w-6xl border-t border-hairline px-4 py-5 text-[13px] sm:px-6">© {year} مدرِس، صُنع في مصر</p>
    </footer>
  );
}
