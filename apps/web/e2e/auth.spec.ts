import { expect, test, type Page } from '@playwright/test';
import { mock } from './mock-api';
import { settle } from './settle';

const LOCAL_HOST = '127.0.0.1:3001';

function trackForeign(page: Page): string[] {
  const foreign: string[] = [];
  page.on('request', (r) => {
    if (new URL(r.url()).host !== LOCAL_HOST) foreign.push(r.url());
  });
  return foreign;
}

const session = { accessToken: 'e2e.token.sig', user: { id: 'u1', email: 'sami@example.com' }, tenant: { id: 't1', slug: 'mr-sami' } };

test.beforeEach(async () => {
  await mock.reset();
});

test.describe('auth pages', () => {
  test('the Header CTA into /signup is a full document navigation, so the Turnstile CSP applies (P5-CSP-NAV)', async ({ page }) => {
    await page.goto('/');
    await settle(page);
    const docs: { url: string; csp: string }[] = [];
    page.on('response', (r) => {
      if (r.request().resourceType() === 'document') docs.push({ url: r.url(), csp: r.headers()['content-security-policy'] ?? '' });
    });
    await page.locator('header').getByRole('link', { name: 'ابدأ مجاناً' }).click();
    await page.waitForURL('**/signup');
    await expect(page.getByLabel('اسمك زي ما هيظهر للطلاب')).toBeVisible();
    const nav = await page.evaluate(() => (performance.getEntriesByType('navigation')[0] as PerformanceNavigationTiming).name);
    expect(new URL(nav).pathname).toBe('/signup');
    const signupDoc = docs.find((d) => new URL(d.url).pathname === '/signup');
    expect(signupDoc?.csp).toContain('https://challenges.cloudflare.com');
  });

  test('signup: slug lowercased + checked once, posts acceptTerms/slug with the CSRF header, lands on /dashboard?welcome=1', async ({ page }) => {
    await mock.on('GET', '/public/slug-available', { body: { slug: 'mr-sami', available: true, reason: null } });
    await mock.on('POST', '/auth/web/signup', { status: 201, body: session });
    const foreign = trackForeign(page);

    const res = await page.goto('/signup');
    expect(res?.status()).toBe(200);
    expect(res?.headers()['content-security-policy']).toContain('https://challenges.cloudflare.com');
    await page.getByLabel('اسمك زي ما هيظهر للطلاب').fill('مستر سامي');
    // exact: «أستاذ» is also the start of «أستاذة». The radio itself is visually hidden; its label is the chip.
    await page.getByText('أستاذ', { exact: true }).click();
    await expect(page.getByRole('radio', { name: 'أستاذ', exact: true })).toBeChecked();
    await expect(page.getByRole('radio', { name: 'أستاذة' })).not.toBeChecked();
    await page.getByLabel('الإيميل').fill('sami@example.com');
    await page.getByLabel('كلمة السر').fill('supersecret');
    const slug = page.getByLabel(/رابط صفحتك/);
    await slug.pressSequentially('Mr-Sami', { delay: 30 });
    await expect(slug).toHaveValue('mr-sami');
    await expect(page.getByText('mudarris.online/mr-sami')).toBeVisible();
    await expect(page.getByTestId('slug-status')).toHaveText('✓ متاح');
    await page.getByRole('checkbox', { name: /موافق على الشروط وسياسة الخصوصية/ }).check();
    await page.getByRole('button', { name: 'أنشئ حسابي' }).click();
    await page.waitForURL('**/dashboard?welcome=1');

    const calls = await mock.calls();
    const checks = calls.filter((c) => c.method === 'GET' && c.path.startsWith('/public/slug-available'));
    expect(checks.map((c) => c.path)).toEqual(['/public/slug-available?slug=mr-sami']); // debounced: one check
    const post = calls.find((c) => c.method === 'POST' && c.path === '/auth/web/signup');
    expect(post?.headers['x-mudarris-csrf']).toBe('1');
    expect(post?.body).toEqual({
      email: 'sami@example.com',
      password: 'supersecret',
      teacherName: 'مستر سامي',
      displayName: 'مستر سامي',
      honorific: 'ustaz',
      acceptTerms: true,
      slug: 'mr-sami',
    }); // no turnstileToken: TURNSTILE_SITE_KEY is unset in e2e, so no widget and no script
    expect(foreign).toEqual([]);
  });

  test('a shared /join link lands on /signup and the referral code is sent with the sign-up', async ({ page }) => {
    await mock.on('POST', '/auth/web/signup', { status: 201, body: session });
    await page.goto('/join?ref=T-ABC123');
    await expect(page).toHaveURL(/\/signup\?ref=T-ABC123$/);
    await page.getByLabel('اسمك زي ما هيظهر للطلاب').fill('سامي');
    await page.getByText('مستر', { exact: true }).click();
    await page.getByLabel('الإيميل').fill('sami@example.com');
    await page.getByLabel('كلمة السر').fill('supersecret');
    await page.getByRole('checkbox').check();
    await page.getByRole('button', { name: 'أنشئ حسابي' }).click();
    await page.waitForURL('**/dashboard?welcome=1');
    const post = (await mock.calls()).find((c) => c.path === '/auth/web/signup');
    expect(post?.body).toMatchObject({ ref: 'T-ABC123' });
  });

  test('signup: slug taken shows «مستخدم»; email_taken lands on the email field', async ({ page }) => {
    await mock.on('GET', '/public/slug-available', { body: { slug: 'ahmed', available: false, reason: 'taken' } });
    await mock.on('POST', '/auth/web/signup', { status: 409, body: { error: { code: 'email_taken', message: 'Email is already registered' } } });
    await page.goto('/signup');
    await page.getByLabel(/رابط صفحتك/).fill('ahmed');
    await expect(page.getByTestId('slug-status')).toHaveText('مستخدم');
    await page.getByLabel(/رابط صفحتك/).fill('');
    await page.getByLabel('اسمك زي ما هيظهر للطلاب').fill('أحمد');
    await page.getByText('مستر', { exact: true }).click();
    await page.getByLabel('الإيميل').fill('a@example.com');
    await page.getByLabel('كلمة السر').fill('supersecret');
    await page.getByRole('checkbox').check();
    await page.getByRole('button', { name: 'أنشئ حسابي' }).click();
    await expect(page.getByText('الإيميل ده متسجل قبل كده')).toBeVisible();
    await expect(page).toHaveURL(/\/signup$/);
  });

  test('/reset-password#token=xyz: fragment cleared, no-referrer + no-store, no foreign request, posts the token', async ({ page }) => {
    await mock.on('POST', '/auth/password-reset/confirm', { status: 204 });
    const foreign = trackForeign(page);
    const res = await page.goto('/reset-password#token=xyz');
    expect(res?.headers()['referrer-policy']).toBe('no-referrer');
    expect(res?.headers()['cache-control']).toContain('no-store');
    expect(res?.headers()['content-security-policy']).not.toContain('challenges.cloudflare.com');
    await expect(page.getByLabel('كلمة السر الجديدة')).toBeVisible();
    expect(page.url()).toMatch(/\/reset-password$/);
    expect(await page.locator('script[src^="http"]').count()).toBe(0);

    await page.getByLabel('كلمة السر الجديدة').fill('brandnew123');
    await page.getByLabel('أكّد كلمة السر').fill('brandnew123');
    await page.getByRole('button', { name: 'غيّر كلمة السر' }).click();
    await expect(page.getByText('اتغيرت كلمة السر. افتح التطبيق وادخل بيها.')).toBeVisible();
    const post = (await mock.calls()).find((c) => c.path === '/auth/password-reset/confirm');
    expect(post?.body).toEqual({ token: 'xyz', newPassword: 'brandnew123' });
    await settle(page);
    expect(foreign).toEqual([]);
  });

  test('login with ?next=//evil.com ends on /dashboard', async ({ page }) => {
    await mock.on('POST', '/auth/web/login', { body: { ...session, mustChangePassword: false } });
    await page.goto('/login?next=//evil.com');
    await page.getByLabel('الإيميل').fill('sami@example.com');
    await page.getByLabel('كلمة السر').fill('whatever1');
    await page.getByRole('button', { name: 'ادخل', exact: true }).click();
    await page.waitForURL((u) => u.pathname === '/dashboard');
    expect(new URL(page.url()).host).toBe(LOCAL_HOST);
    const post = (await mock.calls()).find((c) => c.path === '/auth/web/login');
    expect(post?.headers['x-mudarris-csrf']).toBe('1');
  });

  test('login on a slow phone: what is typed before the scripts arrive is sent, not reported as empty', async ({ page }) => {
    await mock.on('POST', '/auth/web/login', { body: { ...session, mustChangePassword: false } });
    // Hold every script back: the server HTML is on screen and can be typed into, React has not taken over yet.
    let release!: () => void;
    const held = new Promise<void>((resolve) => (release = resolve));
    await page.route('**/_next/static/**/*.js', async (route) => {
      await held;
      await route.continue();
    });
    await page.goto('/login', { waitUntil: 'commit' });
    const submit = page.getByRole('button', { name: 'ادخل', exact: true });
    await expect(submit).toBeDisabled();
    await page.getByLabel('الإيميل').fill('sami@example.com');
    await page.getByLabel('كلمة السر').fill('whatever1');
    release();
    await submit.click(); // waits for the button to be enabled, that is for hydration
    await page.waitForURL((u) => u.pathname === '/dashboard');
    const post = (await mock.calls()).find((c) => c.path === '/auth/web/login');
    expect(post?.body).toMatchObject({ email: 'sami@example.com', password: 'whatever1' });
  });

  test('login with mustChangePassword shows the message and links /forgot-password', async ({ page }) => {
    await mock.on('POST', '/auth/web/login', { body: { ...session, mustChangePassword: true } });
    await mock.on('POST', '/auth/web/logout', { status: 204 });
    await page.goto('/login');
    await page.getByLabel('الإيميل').fill('sami@example.com');
    await page.getByLabel('كلمة السر').fill('whatever1');
    await page.getByRole('button', { name: 'ادخل', exact: true }).click();
    await expect(page.getByRole('heading', { name: 'لازم تغيّر كلمة السر' })).toBeVisible();
    await expect(page.getByRole('link', { name: /لينك تغيير كلمة السر/ })).toHaveAttribute('href', '/forgot-password');
    await expect(page).toHaveURL(/\/login$/);
  });

  test('forgot-password always shows the same confirmation', async ({ page }) => {
    await mock.on('POST', '/auth/password-reset/request', { status: 202, body: { status: 'accepted' } });
    await page.goto('/forgot-password');
    await page.getByLabel('الإيميل').fill('nobody@example.com');
    await page.getByRole('button', { name: 'ابعت اللينك' }).click();
    await expect(page.getByText('لو الإيميل متسجل هيوصلك لينك خلال دقايق')).toBeVisible();
  });
});
