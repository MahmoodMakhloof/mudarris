import Link from 'next/link';
import { Button } from './Button';
import { Logo } from './Logo';

const NAV = [
  { href: '/#features', label: 'المميزات', hideOnMobile: true },
  { href: '/pricing', label: 'الأسعار', hideOnMobile: true },
  { href: '/download', label: 'التطبيقات', hideOnMobile: true },
  { href: '/login', label: 'دخول', hideOnMobile: false },
] as const;

export function Header() {
  return (
    <header className="sticky top-0 z-30 border-b border-hairline bg-bg">
      <div className="mx-auto flex max-w-6xl items-center justify-between gap-x-4 gap-y-3 px-4 py-2.5 sm:px-6">
        <Link href="/" aria-label="الرئيسية" className="inline-flex min-h-11 items-center">
          <Logo variant="lockup" size={34} />
        </Link>
        <nav aria-label="القائمة الرئيسية" className="flex items-center gap-4 sm:gap-5 text-[15px] font-medium">
          {NAV.map((n) => (
            <Link
              key={n.href}
              href={n.href}
              className={`inline-flex min-h-11 items-center py-2 text-text-muted hover:text-text ${n.hideOnMobile ? 'max-sm:hidden' : ''}`}
            >
              {n.label}
            </Link>
          ))}
          <Button native href="/signup">ابدأ مجاناً</Button>
        </nav>
      </div>
    </header>
  );
}
