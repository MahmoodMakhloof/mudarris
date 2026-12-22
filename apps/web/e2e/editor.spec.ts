import { deflateSync } from 'node:zlib';
import { expect, test } from '@playwright/test';
import { mock } from './mock-api';

// NOTE: written but not run in the Task 14 session (the Playwright browser cache was empty and there was no network).

const PROFILE = {
  slug: 'mr-sami',
  displayName: 'سامي',
  honorific: 'mister',
  gender: 'male',
  subjects: ['فيزياء'],
  gradesTaught: ['3rd_secondary'],
  contactPhone: '01012345678',
  slogan: 'الفيزيا فهم',
  bio: null,
  registrationOpen: true,
  accent: 'sapphire',
  pageShowSchedule: false,
  logoVersion: null,
  coverVersion: null,
  links: [],
};

const crcTable = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
const crc32 = (b: Buffer) => {
  let c = 0xffffffff;
  for (const x of b) c = crcTable[(c ^ x) & 0xff]! ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
};
function chunk(type: string, data: Buffer): Buffer {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(td));
  return Buffer.concat([len, td, crc]);
}
/** A real, valid PNG (noisy so it does not compress to nothing). */
function png(w: number, h: number): Buffer {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(w, 0);
  ihdr.writeUInt32BE(h, 4);
  ihdr[8] = 8;
  ihdr[9] = 2; // RGB
  const row = 1 + w * 3;
  const raw = Buffer.alloc(row * h);
  for (let y = 0; y < h; y++) for (let x = 0; x < w * 3; x++) raw[y * row + 1 + x] = (x * 7 + y * 13) & 0xff;
  return Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}

test.beforeEach(async ({ page }) => {
  await mock.reset();
  // The session comes from the HttpOnly refresh cookie in production; the mock answers the refresh directly.
  await mock.on('POST', '/auth/web/refresh', { body: { accessToken: 'e2e.token.sig' } });
  await mock.on('GET', '/profile', { body: PROFILE });
  await mock.on('GET', '/auth/me', { body: { sub: 'u1', tid: 't1', role: 'owner', perms: ['manage_settings'] } });
  await page.goto('/dashboard');
  await expect(page.getByLabel('اسمك', { exact: true })).toBeVisible();
});

test('load, edit the slogan, save: /sync/commands then /web-api/revalidate (which asks the API for the slug)', async ({ page }) => {
  // Echo each command as applied (intercepted in the browser: the mock only takes static replies).
  await page.route('**/api/sync/commands', async (route) => {
    const body = route.request().postDataJSON() as { commands: { commandId: string }[] };
    await route.fulfill({ json: { results: body.commands.map((c) => ({ commandId: c.commandId, status: 'applied' })), seq: 1 } });
  });
  const revalidated = page.waitForResponse((r) => new URL(r.url()).pathname === '/web-api/revalidate' && r.request().method() === 'POST');
  await page.getByLabel('الشعار (جملة قصيرة)').fill('شعار جديد من e2e');
  await page.getByRole('button', { name: 'احفظ' }).click();
  await expect(page.getByText('اتحفظ')).toBeVisible();
  const res = await revalidated;
  expect(res.status()).toBe(200);
  expect(await res.json()).toEqual({ revalidated: 'mr-sami' });
  const calls = await mock.calls();
  expect(calls.some((c) => c.method === 'GET' && c.path === '/profile' && c.headers.authorization === 'Bearer e2e.token.sig')).toBe(true);
});

test('upload an 800x800 PNG as logo: POST /profile/media/logo with webp or jpeg, body within 524288 bytes', async ({ page }) => {
  let captured: { type: string; size: number; magic: string } | null = null;
  await page.route('**/api/profile/media/logo', async (route) => {
    const req = route.request();
    const buf = req.postDataBuffer() ?? Buffer.alloc(0);
    captured = { type: req.headers()['content-type'] ?? '', size: buf.length, magic: buf.subarray(0, 4).toString('latin1') };
    await route.fulfill({ json: { kind: 'logo', version: 'abcdef0123456789' } });
  });
  await page.locator('input[type="file"][data-kind="logo"]').setInputFiles({ name: 'logo.png', mimeType: 'image/png', buffer: png(800, 800) });
  await expect.poll(() => captured).not.toBeNull();
  expect(['image/webp', 'image/jpeg']).toContain(captured!.type);
  expect(captured!.size).toBeGreaterThan(0);
  expect(captured!.size).toBeLessThanOrEqual(524288);
  expect(captured!.magic.startsWith('RIFF') || captured!.magic.startsWith('\xff\xd8')).toBe(true);
});

test('a slug that is taken shows «مستخدم» and cannot be applied', async ({ page }) => {
  await mock.on('GET', '/public/slug-available', { body: { slug: 'ahmed', available: false, reason: 'taken' } });
  // exact: the confirm dialog is labelled «نغيّر رابط صفحتك؟», which a substring match also picks up.
  await page.getByLabel('رابط صفحتك', { exact: true }).fill('ahmed');
  await expect(page.getByTestId('slug-status')).toHaveText('مستخدم');
  await expect(page.getByRole('button', { name: 'غيّر الرابط' })).toBeDisabled();
});

test('a slug that passes the check but is rejected on save (race) shows «مستخدم» on the field', async ({ page }) => {
  await mock.on('GET', '/public/slug-available', { body: { slug: 'ahmed', available: true, reason: null } });
  await mock.on('PUT', '/profile/slug', { status: 409, body: { error: { code: 'slug_taken', message: 'taken' } } });
  await page.getByLabel('رابط صفحتك', { exact: true }).fill('ahmed');
  await expect(page.getByTestId('slug-status')).toHaveText('✓ متاح');
  await page.getByRole('button', { name: 'غيّر الرابط' }).click();
  await page.getByRole('button', { name: 'أيوه، غيّره' }).click();
  await expect(page.getByRole('alert').filter({ hasText: 'مستخدم' })).toBeVisible();
});
