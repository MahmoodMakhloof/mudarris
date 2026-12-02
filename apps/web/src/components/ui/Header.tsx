import Link from 'next/link';
import { Button } from './Button';
import { Logo } from './Logo';

const NAV = [
  { href: '/#features', label: 'المميزات' },
  { href: '/pricing', label: 'الأسعار' },
  { href: '/login', label: 'دخول' },
] as const;

export function Header() {
  return (
    <header className="border-b border-hairline bg-bg">
      <div className="mx-auto flex max-inline-size-6xl flex-wrap items-center justify-between gap-x-6 gap-y-3 px-4 py-3">
        <Link href="/" aria-label="الرئيسية" className="inline-flex">
          <Logo variant="wordmark" size={36} />
        </Link>
        <nav aria-label="القائمة الرئيسية" className="flex items-center gap-5 text-[15px] font-medium">
          {NAV.map((n) => (
            <Link key={n.href} href={n.href} className="text-text-muted hover:text-text">
              {n.label}
            </Link>
          ))}
          <Button href="/signup">ابدأ مجاناً</Button>
        </nav>
      </div>
    </header>
  );
}
