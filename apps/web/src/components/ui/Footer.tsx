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
      { href: '/contact', label: 'كلّمنا' },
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
    <footer className="md-foot bg-surface text-[15px] text-text-muted">
      <div className="md-wrap grid grid-cols-2 gap-x-6 gap-y-10 py-14 lg:grid-cols-[1.4fr_1.6fr_1fr_1fr]">
        <div className="max-lg:col-span-2">
          <Logo variant="lockup" size={40} />
          <p className="mt-4 max-w-[30ch] leading-[1.8]">إدارة الدروس والحضور والحسابات، ومتابعة ولي الأمر.</p>
        </div>
        {GROUPS.map((g, i) => (
          <nav key={g.title} aria-label={g.title} className={i === 0 ? 'max-sm:col-span-2' : undefined}>
            <h2 className="text-[15px] font-bold text-text">{g.title}</h2>
            <ul className="mt-1">
              {g.links.map((l) => (
                <li key={l.href}>
                  <Link href={l.href} prefetch={false} className="inline-flex min-h-11 items-center hover:text-text">
                    {l.label}
                  </Link>
                </li>
              ))}
            </ul>
          </nav>
        ))}
      </div>
      <div className="md-wrap">
        <p className="border-t border-hairline py-6 text-[14px]">© {year} مدرِس، صُنع في مصر</p>
      </div>
    </footer>
  );
}
