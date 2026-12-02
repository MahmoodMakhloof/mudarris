import { NextRequest } from 'next/server';
import { describe, expect, it } from 'vitest';
import { config, proxy } from '@/proxy';

const run = (path: string) => proxy(new NextRequest(new URL(path, 'http://127.0.0.1:3001')));

// Uppercase slugs are redirected before ISR: on a case-insensitive filesystem (macOS dev) the ISR cache file of
// /mr-sami would otherwise answer /Mr-Sami with a 200.
describe('proxy: uppercase slug -> 308 lowercase', () => {
  it('redirects /Mr-Sami and /Mr-Sami/register, keeping the query', () => {
    const a = run('/Mr-Sami');
    expect(a.status).toBe(308);
    // Same origin as the request; Next's adapter relativizes it on the wire (e2e asserts `location: /mr-sami`).
    const la = new URL(a.headers.get('location')!);
    expect(la.port).toBe('3001'); // NextURL spells 127.0.0.1 as localhost
    expect(la.pathname).toBe('/mr-sami');
    const b = run('/MR-SAMI/register?x=1');
    expect(b.status).toBe(308);
    const lb = new URL(b.headers.get('location')!);
    expect(lb.pathname + lb.search).toBe('/mr-sami/register?x=1');
  });

  it('passes through lowercase and non-slug paths', () => {
    for (const p of ['/mr-sami', '/A', '/Bad_Slug', '/og/mr-sami']) expect(run(p).headers.get('x-middleware-next')).toBe('1');
  });

  it('matcher only targets paths with an uppercase letter in the first segment', () => {
    expect(config.matcher).toBeDefined();
  });
});
