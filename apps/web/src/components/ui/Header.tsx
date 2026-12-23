import Link from 'next/link';
import type { Accent } from '@/content/home';
import { Button } from './Button';
import { Logo } from './Logo';

const NAV = [
  { href: '/#features', label: 'المميزات' },
  { href: '/pricing', label: 'الأسعار' },
  { href: '/download', label: 'التطبيقات' },
] as const;

/** With an `accent` it is the top of the page's coloured band. Its styles are in marketing.css (SitePage imports it). */
export function Header({ accent }: { accent?: Accent }) {
  return (
    <header data-accent={accent} className={accent ? 'md-band' : 'border-b border-hairline bg-surface'}>
      <div className="md-wrap md-head">
        {/* The home page is not prefetched (here or as /#features): that would pull its picture into every other page. */}
        <Link href="/" prefetch={false} aria-label="الرئيسية" className="inline-flex min-h-11 items-center">
          <Logo variant="lockup" size={42} />
        </Link>
        <nav aria-label="القائمة الرئيسية">
          {/* The footer has these too: a phone's header has room for two. */}
          {NAV.map((n) => (
            <Link key={n.href} href={n.href} prefetch={n.href.startsWith('/#') ? false : undefined} className="inline-flex min-h-11 items-center max-sm:hidden">
              {n.label}
            </Link>
          ))}
          <Link href="/login" className="md-head__in inline-flex min-h-11 items-center">
            دخول
          </Link>
          <Button native href="/signup" className="md-head__cta">
            ابدأ مجاناً
          </Button>
        </nav>
      </div>
    </header>
  );
}
