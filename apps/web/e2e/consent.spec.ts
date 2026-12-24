import { expect, test } from '@playwright/test';
import { mock } from './mock-api';

const CODE = '7K3M-9PQ2-XYZA';
const TEXT = 'بصفتي ولي أمر الطالب، أوافق على أن يحتفظ المدرس ببيانات الطالب على منصة مدرِس ويستخدمها لمتابعته الدراسية فقط.\n\nيمكنني في أي وقت أن أطلب مسح البيانات أو أن أسحب هذه الموافقة.';
const welcome = {
  scope: 'parent',
  student: { name: 'عمر طارق' },
  teacher: { displayName: 'سامي عادل', honorific: 'mister', gender: 'male', branding: null },
  consent: { version: 2, text: TEXT, status: 'none', at: null, source: null, guardianName: null },
};

test.beforeEach(async () => {
  await mock.reset();
});

/** The admin panel, opened by somebody who is signed in. */
const signedIn = () => {
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const token = `${b64({ alg: 'HS256', typ: 'JWT' })}.${b64({ sub: 'a1', email: 'admin@mudarris.online', exp: Math.floor(Date.now() / 1000) + 900 })}.sig`;
  return mock.on('POST', '/admin/auth/refresh', { body: { accessToken: token } });
};

test.describe('the guardian', () => {
  test('opens the link from WhatsApp, agrees once, and finds the app; the code is in no address', async ({ page }) => {
    await mock.on('POST', '/public/family/welcome', { body: welcome });
    await mock.on('POST', '/public/family/consent', { body: { version: 2, status: 'given', at: '2026-12-24T05:00:00.000Z', source: 'link', guardianName: 'طارق حسن' } });
    await page.setViewportSize({ width: 390, height: 780 });
    const asked: string[] = [];
    page.on('request', (r) => asked.push(r.url()));
    const res = await page.goto(`/parent#${CODE}`);
    expect(res!.headers()['referrer-policy']).toBe('no-referrer');
    expect(res!.headers()['cache-control']).toContain('no-store');
    await expect(page.getByRole('heading', { name: 'متابعة عمر طارق' })).toBeVisible();
    await expect(page.getByText('مع مستر سامي عادل')).toBeVisible();
    await page.getByLabel('اسم ولي الأمر').fill('طارق حسن');
    await page.getByRole('checkbox').check();
    await page.getByRole('button', { name: 'موافق' }).click();
    await expect(page.getByText('موافقة ولي الأمر متسجلة من 24 ديسمبر 2026')).toBeVisible();
    await expect(page.getByRole('heading', { name: 'نزّل تطبيق العائلة' })).toBeVisible();
    expect((await mock.calls()).find((c) => c.path === '/public/family/consent')?.body).toEqual({ code: CODE, version: 2, guardianName: 'طارق حسن' });
    expect(asked.filter((u) => u.split('#')[0]!.includes('7K3M'))).toEqual([]);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  });

  test('scans the card with the phone\'s own camera and lands on the same page', async ({ page }) => {
    await mock.on('POST', '/public/family/welcome', { body: { ...welcome, consent: null } });
    await page.goto(`/p#${CODE}`);
    await page.waitForURL(`**/parent#${CODE}`);
    await expect(page.getByRole('heading', { name: 'متابعة عمر طارق' })).toBeVisible();
    await expect(page.getByTestId('code')).toHaveText(CODE);
    await expect(page.getByRole('checkbox')).toHaveCount(0);
  });

  test('signs a paper instead; there is none while nobody is asked', async ({ page }) => {
    await mock.on('GET', '/public/consent', { body: { version: 2, text: TEXT } });
    await page.goto('/consent');
    await expect(page.getByRole('heading', { name: 'موافقة ولي الأمر' })).toBeVisible();
    await page.emulateMedia({ media: 'print' });
    await expect(page.getByRole('button', { name: 'اطبع الورقة' })).toBeHidden();
    await expect(page.getByText('التوقيع:')).toBeVisible();
    await mock.on('GET', '/public/consent', { status: 404, body: { error: { code: 'not_found', message: 'x' } } });
    expect((await page.goto('/consent'))!.status()).toBe(404);
  });
});

test('the admin panel leads to the text and its switch', async ({ page }) => {
  const consent = { asked: false, version: 1, acceptedFrom: 1, text: TEXT, texts: [{ version: 1, text: TEXT, createdAt: '2026-12-24T01:00:00.000Z' }], history: [] };
  await signedIn();
  await mock.on('GET', '/admin/consent', { body: consent });
  await mock.on('PUT', '/admin/consent', { body: { ...consent, asked: true } });
  await page.goto('/admin/consent');
  await expect(page.getByRole('link', { name: 'موافقة ولي الأمر' })).toHaveAttribute('aria-current', 'page');
  await expect(page.getByText('مش شغّال')).toBeVisible();
  await page.getByRole('button', { name: 'ابدأ اطلبها' }).click();
  const dlg = page.getByRole('dialog');
  await expect(dlg.getByRole('alert')).toContainText('مسودة');
  await dlg.getByLabel(/السبب/).fill('المحامي وافق على النص');
  await dlg.getByRole('button', { name: 'ابدأ اطلبها' }).click();
  await expect(page.getByText('من دلوقتي بنطلب موافقة ولي الأمر')).toBeVisible();
  expect((await mock.calls()).find((c) => c.method === 'PUT')?.body).toEqual({ asked: true, reason: 'المحامي وافق على النص' });
});

test('the admin panel takes the number whoever is stuck writes to', async ({ page }) => {
  await signedIn();
  await mock.on('GET', '/admin/contact', { body: { whatsapp: null, email: 'hello@mudarris.online' } });
  await mock.on('PUT', '/admin/contact', { body: { whatsapp: '201012345678', email: 'hello@mudarris.online' } });
  await page.goto('/admin/contact');
  await expect(page.getByRole('link', { name: 'بيانات التواصل' })).toHaveAttribute('aria-current', 'page');
  await expect(page.getByRole('alert').filter({ hasText: 'مفيش رقم واتساب' })).toBeVisible();
  await page.getByLabel('رقم الواتساب').fill('01012345678');
  await page.getByRole('button', { name: 'احفظ' }).click();
  await expect(page.getByText('اتحفظت، وهتظهر على الموقع خلال دقيقة.')).toBeVisible();
  expect((await mock.calls()).find((c) => c.method === 'PUT')?.body).toEqual({ whatsapp: '01012345678', email: 'hello@mudarris.online' });
});
