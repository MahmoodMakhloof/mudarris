import Link from 'next/link';

const LINKS = [
  { href: '/pricing', label: 'الأسعار' },
  { href: '/privacy', label: 'الخصوصية' },
  { href: '/terms', label: 'الشروط' },
] as const;

export function Footer({ year = new Date().getFullYear() }: { year?: number }) {
  return (
    <footer className="border-t border-hairline bg-bg text-[13px] text-text-muted">
      <div className="mx-auto flex max-inline-size-6xl flex-wrap items-center justify-between gap-3 px-4 py-6">
        <nav aria-label="روابط التذييل" className="flex gap-5">
          {LINKS.map((l) => (
            <Link key={l.href} href={l.href} className="hover:text-text">
              {l.label}
            </Link>
          ))}
        </nav>
        <p>
          © {year} مدرّس · صُنع في مصر
        </p>
      </div>
    </footer>
  );
}
