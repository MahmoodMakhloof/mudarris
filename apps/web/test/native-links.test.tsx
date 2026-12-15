// @vitest-environment jsdom
// Ruling P5-CSP-NAV: links into Turnstile pages (/signup, /<slug>/register) must be full document navigations,
// because a soft navigation keeps the previous page's CSP, which blocks challenges.cloudflare.com.
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { cleanup, render } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';

vi.mock('next/link', () => ({
  default: ({ href, children, ...rest }: { href: string; children: ReactNode }) => (
    <a data-next-link="" href={href} {...rest}>
      {children}
    </a>
  ),
}));

const { Button } = await import('@/components/ui/Button');
const { Header } = await import('@/components/ui/Header');

afterEach(cleanup);

describe('native navigation into Turnstile pages', () => {
  it('Button native renders a plain <a>, not next/link', () => {
    const { container } = render(
      <Button href="/signup" native>
        ابدأ
      </Button>,
    );
    const a = container.querySelector('a[href="/signup"]')!;
    expect(a).not.toBeNull();
    expect(a.hasAttribute('data-next-link')).toBe(false);
  });

  it('Button without native still uses next/link', () => {
    const { container } = render(<Button href="/pricing">x</Button>);
    expect(container.querySelector('a[href="/pricing"]')!.hasAttribute('data-next-link')).toBe(true);
  });

  it('the Header CTA to /signup is native', () => {
    const { container } = render(<Header />);
    const a = container.querySelector('a[href="/signup"]')!;
    expect(a.hasAttribute('data-next-link')).toBe(false);
  });

  it('no source file links /signup or /register through next/link or a non-native Button', () => {
    const SRC = join(__dirname, '../src');
    const walk = (d: string): string[] =>
      readdirSync(d, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? walk(join(d, e.name)) : /\.tsx$/.test(e.name) ? [join(d, e.name)] : []));
    const bad: string[] = [];
    for (const f of walk(SRC)) {
      const src = readFileSync(f, 'utf8');
      for (const m of src.matchAll(/<(Link|Button)\b[^>]*href=\{?["'`]([^"'`]*)["'`]\}?[^>]*>/g)) {
        const target = m[2];
        if (!/^\/signup\b|\/register$/.test(target)) continue;
        if (m[1] === 'Link' || !/\bnative\b/.test(m[0])) bad.push(`${f.slice(SRC.length)}: ${m[0]}`);
      }
    }
    expect(bad).toEqual([]);
  });
});
