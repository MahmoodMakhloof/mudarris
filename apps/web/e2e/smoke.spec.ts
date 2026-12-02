import { expect, test } from '@playwright/test';
import { mock } from './mock-api';
import { settle } from './settle';

test.describe('smoke', () => {
  test('/healthz is 200 ok, text/plain, no-store', async ({ request }) => {
    const res = await request.get('/healthz');
    expect(res.status()).toBe(200);
    expect(await res.text()).toBe('ok');
    expect(res.headers()['content-type']).toContain('text/plain');
    expect(res.headers()['cache-control']).toContain('no-store');
  });

  test('/ is rtl Arabic, has a CSP, and logs no console errors', async ({ page }) => {
    const errors: string[] = [];
    page.on('console', (m) => {
      if (m.type() !== 'error') return;
      // Interim: the Header prefetches /login and /signup, which 404 until Tasks 11/13 add them. Remove then.
      const at = m.location().url ? new URL(m.location().url) : null;
      if (at && at.searchParams.has('_rsc') && ['/login', '/signup'].includes(at.pathname)) return;
      errors.push(`${m.text()} ${m.location().url}`);
    });
    page.on('pageerror', (e) => errors.push(e.message));

    const res = await page.goto('/');
    expect(res?.status()).toBe(200);
    const headers = res!.headers();
    expect(headers['content-security-policy']).toContain("frame-ancestors 'none'");
    expect(headers['x-powered-by']).toBeUndefined();
    await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
    await expect(page.locator('html')).toHaveAttribute('lang', 'ar');
    await settle(page);
    expect(errors).toEqual([]);
  });

  test('next/font variables win over the tokens.css font stacks (preflight C12)', async ({ page }) => {
    await page.goto('/');
    await page.evaluate(() => document.fonts.ready);
    const f = await page.evaluate(async () => {
      const root = getComputedStyle(document.documentElement);
      const first = (stack: string) => stack.split(',')[0].trim().replace(/^["']|["']$/g, '');
      return {
        plexVar: root.getPropertyValue('--font-plex').trim(),
        messiriVar: root.getPropertyValue('--font-el-messiri').trim(),
        plexFamily: first(root.getPropertyValue('--font-plex')),
        messiriFamily: first(root.getPropertyValue('--font-el-messiri')),
        body: getComputedStyle(document.body).fontFamily,
        bodyFirst: first(getComputedStyle(document.body).fontFamily),
        h1: getComputedStyle(document.querySelector('h1')!).fontFamily,
        h1First: first(getComputedStyle(document.querySelector('h1')!).fontFamily),
        // The self-hosted faces behind the next/font family actually load (Arabic glyphs).
        bodyFaces: (await document.fonts.load(`16px "${first(getComputedStyle(document.body).fontFamily)}"`, 'مدرّس')).length,
        h1Faces: (await document.fonts.load(`700 16px "${first(getComputedStyle(document.querySelector('h1')!).fontFamily)}"`, 'مدرّس')).length,
        letterSpacing: getComputedStyle(document.body).letterSpacing,
      };
    });
    expect(f.plexVar).not.toBe('');
    expect(f.messiriVar).not.toBe('');
    // The next/font family comes first, then the token fallback stack.
    expect(f.bodyFirst).toBe(f.plexFamily);
    expect(f.bodyFirst).not.toBe('IBM Plex Sans Arabic');
    expect(f.body).toContain('IBM Plex Sans Arabic');
    expect(f.h1First).toBe(f.messiriFamily);
    expect(f.h1First).not.toBe('El Messiri');
    expect(f.h1).toContain('El Messiri');
    expect(f.bodyFaces).toBeGreaterThan(0);
    expect(f.h1Faces).toBeGreaterThan(0);
    expect(['normal', '0px']).toContain(f.letterSpacing);
  });

  test('brand icons are served from public/ and no third-party request is made', async ({ page, request }) => {
    const external: string[] = [];
    page.on('request', (r) => {
      const u = new URL(r.url());
      if (u.hostname !== '127.0.0.1') external.push(r.url());
    });
    await page.goto('/');
    await settle(page);
    expect(external).toEqual([]);
    for (const p of ['/favicon.ico', '/favicon.svg', '/icon-180.png', '/og-default-1200x630.png', '/brand/wordmark-light.svg']) {
      expect((await request.get(p)).status(), p).toBe(200);
    }
  });

  test('/api is proxied to the API in e2e and the mock is programmable', async ({ request }) => {
    await mock.on('GET', '/public/slug-available', { status: 200, body: { slug: 'ahmed', available: true, reason: null } });
    const res = await request.get('/api/public/slug-available?slug=ahmed');
    expect(res.status()).toBe(200);
    expect(await res.json()).toEqual({ slug: 'ahmed', available: true, reason: null });
    await mock.reset();
  });

  test('unknown pages render the Arabic 404 inside the rtl layout', async ({ page }) => {
    const res = await page.goto('/this/does/not/exist');
    expect(res?.status()).toBe(404);
    await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
    await expect(page.locator('h1')).toContainText('مش موجودة');
  });
});
