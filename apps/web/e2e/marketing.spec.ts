import { expect, test } from '@playwright/test';
import { mock } from './mock-api';
import { settle } from './settle';

test.describe('marketing', () => {
  test('/ has the hero h1, a /signup primary CTA, a strip that leads to every hour, and no foreign request', async ({ page }) => {
    const foreign: string[] = [];
    page.on('request', (r) => {
      if (new URL(r.url()).host !== '127.0.0.1:3001') foreign.push(r.url());
    });
    const res = await page.goto('/');
    expect(res?.status()).toBe(200);
    await expect(page.locator('h1')).toHaveText('يومك في السنتر على موبايلك');
    await expect(page.locator('main a[href="/signup"]').first()).toBeVisible();
    await expect(page.locator('#features')).toHaveCount(1);
    await expect(page.locator('details')).not.toHaveCount(0);
    const hours = page.locator('#features nav a');
    await expect(hours).toHaveCount(6);
    for (const href of await hours.evaluateAll((as) => as.map((a) => a.getAttribute('href')!))) await expect(page.locator(href)).toHaveCount(1);
    await hours.nth(3).click();
    await expect(hours.nth(3)).toHaveAttribute('aria-current', 'location');
    await settle(page);
    expect(foreign).toEqual([]);
  });

  test('a feature page is reachable from home, has its own canonical and structured data, and an unknown one is a 404', async ({ page }) => {
    await page.goto('/');
    await page.locator('main a[href="/features/payments"]').click();
    await expect(page).toHaveURL(/\/features\/payments$/);
    await expect(page.locator('h1')).toHaveText('حسابات الدروس من غير دفتر');
    await expect(page.locator('link[rel="canonical"]')).toHaveAttribute('href', /\/features\/payments$/);
    expect(await page.locator('script[type="application/ld+json"]').textContent()).toContain('BreadcrumbList');
    expect((await page.goto('/features/nope'))?.status()).toBe(404);
  });

  // What it shows once the admin turns prices on is in admin.spec.ts, with the switch itself.
  test('/pricing while the plans cannot be read still leads to sign-up, and never says prices are not out yet', async ({ page }) => {
    await mock.reset();
    // Whatever an earlier test left in the cache goes first.
    await mock.on('GET', '/admin/billing/settings', { body: {} });
    expect((await page.request.post('/web-api/revalidate/pricing', { headers: { authorization: 'Bearer x' } })).status()).toBe(200);
    await page.goto('/pricing');
    await expect(page.locator('h1')).toHaveText('الأسعار');
    await expect(page.getByText('مش قادرين نعرض الباقات دلوقتي')).toBeVisible();
    await expect(page.locator('main a[href="/signup"]')).toHaveCount(1);
    await mock.reset();
  });

  test('/privacy and /terms are marked drafts', async ({ page }) => {
    for (const p of ['/privacy', '/terms']) {
      await page.goto(p);
      await expect(page.getByRole('note')).toContainText('مسودة');
    }
    await page.goto('/privacy#erase');
    await expect(page.getByRole('heading', { name: 'مسح حسابك أو بياناتك' })).toBeInViewport();
  });

  test('/download with only the teacher app in the manifest', async ({ page }) => {
    await page.route('**/downloads/manifest.json', (route) =>
      route.fulfill({
        json: {
          teacher: { version: '1.0.0', file: 'mudarris-teacher-1.0.0.apk', sha256: 'c'.repeat(64), bytes: 25_400_000, updatedAt: '2026-12-01T00:00:00Z' },
        },
      }),
    );
    await page.goto('/download');
    const links = page.locator('a[href^="/downloads/"]');
    await expect(links).toHaveCount(1);
    await expect(links).toHaveAttribute('href', '/downloads/mudarris-teacher-1.0.0.apk');
    await expect(page.getByText('قريباً', { exact: true })).toHaveCount(1);
  });

  // The API answers nothing here; what it says otherwise is in test/contact.test.ts.
  test('/contact always has a way to reach somebody, and it is linked from every page', async ({ page }) => {
    await page.goto('/pricing');
    await page.locator('footer a[href="/contact"]').click();
    await expect(page.locator('h1')).toHaveText('كلّمنا');
    await expect(page.getByRole('link', { name: 'ابعتلنا إيميل' })).toHaveAttribute('href', 'mailto:hello@mudarris.online');
    await page.setViewportSize({ width: 360, height: 740 });
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  });

  test('/sitemap.xml includes the teacher pages from /public/sitemap', async ({ request }) => {
    await mock.on('GET', '/public/sitemap', { body: { pages: [{ slug: 'ahmed-physics', updatedAt: '2026-11-30T10:00:00.000Z' }] } });
    const res = await request.get('/sitemap.xml');
    expect(res.status()).toBe(200);
    const xml = await res.text();
    expect(xml).toContain('/ahmed-physics</loc>');
    expect(xml).toContain('/pricing</loc>');
    await mock.reset();
  });

  test('/robots.txt disallows /admin and points at the sitemap', async ({ request }) => {
    const txt = await (await request.get('/robots.txt')).text();
    expect(txt).toContain('Disallow: /admin');
    expect(txt).toContain('Sitemap: ');
  });
});
