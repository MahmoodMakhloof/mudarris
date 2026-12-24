import { expect, test } from '@playwright/test';
import { mock } from './mock-api';

// ISR caches each slug's API read for 60 s, so every scenario uses its own slug.
const page = (slug: string, over: Record<string, unknown> = {}) => ({
  kind: 'page',
  slug,
  displayName: 'سامي',
  honorific: 'mister',
  gender: 'male',
  subjects: ['فيزياء'],
  gradesTaught: ['3rd_secondary'],
  slogan: 'الفيزيا مش حفظ… الفيزيا فهم.',
  bio: 'بكالوريوس علوم.\nمدرس أول.',
  contactPhone: '01012345678',
  accent: 'blue',
  logoUrl: null,
  coverUrl: null,
  links: [{ platform: 'facebook', url: 'https://facebook.com/mr.sami' }],
  registrationOpen: true,
  schedule: [
    {
      id: '0192a6f0-0000-7000-8000-000000000001',
      name: 'تالتة ثانوي – أ',
      subject: 'فيزياء',
      gradeYear: '3rd_secondary',
      isOnline: false,
      full: false,
      slots: [{ day: 'saturday', time: '16:00', durationMinutes: 90, location: 'سنتر النور' }],
    },
  ],
  updatedAt: '2026-11-30T10:00:00.000Z',
  ...over,
});

test.describe('teacher page', () => {
  test.beforeAll(async () => {
    await mock.on('GET', '/public/t/mr-sami', { body: page('mr-sami') });
    await mock.on('GET', '/public/t/old-sami', { body: { kind: 'moved', slug: 'mr-sami' } });
    await mock.on('GET', '/public/t/closed-sami', { body: page('closed-sami', { registrationOpen: false, schedule: [] }) });
  });
  test.afterAll(async () => {
    await mock.reset();
  });

  test('/mr-sami renders the name, the register CTA, the og:image and JSON-LD; no foreign request', async ({ page: p }) => {
    const foreign: string[] = [];
    p.on('request', (r) => {
      if (new URL(r.url()).host !== '127.0.0.1:3001') foreign.push(r.url());
    });
    const res = await p.goto('/mr-sami');
    expect(res?.status()).toBe(200);
    await expect(p.locator('h1')).toHaveText('مستر سامي');
    await expect(p.locator('main')).toHaveAttribute('data-accent', 'blue');
    await expect(p.locator('a[href="/mr-sami/register"]').filter({ visible: true })).toHaveText('سجّل دلوقتي');
    // On top, and with the other ways to reach him.
    await expect(p.locator('a[href="https://wa.me/201012345678"]')).toHaveCount(2);
    await expect(p.locator('a[href="/mr-sami/register?group=0192a6f0-0000-7000-8000-000000000001"]')).toHaveCount(1);
    await expect(p.locator('meta[property="og:image"]')).toHaveAttribute('content', /\/og\/mr-sami\?v=[0-9a-f]{8}$/);
    await expect(p.locator('link[rel="canonical"]')).toHaveAttribute('href', /\/mr-sami$/);
    const ld = JSON.parse((await p.locator('script[type="application/ld+json"]').textContent()) ?? '{}');
    expect(ld).toMatchObject({ '@type': 'Person', name: 'مستر سامي', jobTitle: 'مدرس فيزياء' });
    await expect(p.getByText('4:00 م – 5:30 م').first()).toBeVisible();
    expect(foreign).toEqual([]);
  });

  test('registration closed and no schedule: no CTA, no schedule heading', async ({ page: p }) => {
    await p.goto('/closed-sami');
    await expect(p.locator('h1')).toHaveText('مستر سامي');
    await expect(p.locator('a[href$="/register"]')).toHaveCount(0);
    await expect(p.getByText('مواعيد المجموعات')).toHaveCount(0);
  });

  test('/Mr-Sami -> 308 -> /mr-sami', async ({ request }) => {
    const res = await request.get('/Mr-Sami', { maxRedirects: 0 });
    expect(res.status()).toBe(308);
    expect(res.headers()['location']).toBe('/mr-sami'); // relative on the wire
    const reg = await request.get('/Mr-Sami/register?x=1', { maxRedirects: 0 });
    expect(reg.status()).toBe(308);
    expect(reg.headers()['location']).toBe('/mr-sami/register?x=1');
  });

  test('an old slug (moved) ends on the new one', async ({ page: p, request }) => {
    const r = await request.get('/old-sami', { maxRedirects: 0 });
    expect(r.status()).toBe(308);
    await p.goto('/old-sami');
    expect(new URL(p.url()).pathname).toBe('/mr-sami');
    await expect(p.locator('h1')).toHaveText('مستر سامي');
  });

  test('/nope -> the 404 page with status 404', async ({ page: p, request }) => {
    const res = await p.goto('/nope');
    expect(res?.status()).toBe(404);
    await expect(p.locator('h1')).toHaveText('الصفحة دي مش موجودة');
    for (const path of ['/%D8%B3%D8%A7%D9%85%D9%8A', '/a', `/${'x'.repeat(40)}`]) expect((await request.get(path)).status()).toBe(404);
  });

  test('/og/mr-sami is a PNG', async ({ request }) => {
    const res = await request.get('/og/mr-sami');
    expect(res.status()).toBe(200);
    expect(res.headers()['content-type']).toBe('image/png');
    expect(res.headers()['cache-control']).toContain('max-age=3600');
    const body = await res.body();
    expect(body.readUInt32BE(16)).toBe(1200);
    expect(body.readUInt32BE(20)).toBe(630);
  });
});
