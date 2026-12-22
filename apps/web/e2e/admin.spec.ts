import { expect, test } from '@playwright/test';
import { mock } from './mock-api';
import { settle } from './settle';

const TENANT_ID = '11111111-1111-4111-8111-111111111111';
const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString('base64url');
const token = () => `${b64({ alg: 'HS256' })}.${b64({ sub: 'a1', sid: 's1', exp: Math.floor(Date.now() / 1000) + 900 })}.sig`;

const row = (i: number) => ({
  id: i === 0 ? TENANT_ID : `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`,
  slug: `teacher-${i}`,
  displayName: `معلم ${i}`,
  status: 'active',
  createdAt: '2026-11-01T10:00:00.000Z',
  ownerEmail: `t${i}@example.com`,
  staffCount: 2,
  activeStudents: i,
  lastActivityAt: '2026-12-01T10:00:00.000Z',
});
const detail = { ...row(0), groupsActive: 3, studentsTotal: 40, familyDevices: 12, pendingRegistrations: 1, staff: [{ email: 't0@example.com', role: 'owner', status: 'active' }] };
const auditItem = (n: number) => ({ id: `aaaaaaaa-0000-4000-8000-${String(n).padStart(12, '0')}`, createdAt: '2026-12-01T10:00:00.000Z', actorType: 'staff', actorId: null, action: `student.created.${n}`, entity: 'student', entityId: null, data: { name: 'سر الطالب' } });

async function signedIn() {
  await mock.on('POST', '/admin/auth/refresh', { body: { accessToken: token() } });
  await mock.on('GET', '/admin/stats', { body: { tenantsByStatus: { active: 7, trial: 2, past_due: 1, suspended: 0 }, signups7d: 4, signups30d: 15, activeStudentsTotal: 321 } });
  await mock.on('GET', '/admin/tenants', {
    body: { items: Array.from({ length: 25 }, (_, i) => row(i)), total: 60, page: 1 },
  });
  await mock.on('GET', `/admin/tenants/${TENANT_ID}`, { body: detail });
  await mock.on('GET', `/admin/tenants/${TENANT_ID}/audit`, { body: { items: [auditItem(1), auditItem(2)], nextBefore: '2026-12-01T10:00:00.123456Z~aaaaaaaa-0000-4000-8000-000000000002' } });
}

test.beforeEach(async () => {
  await mock.reset();
});

test.describe('platform admin', () => {
  test('without a session /admin redirects to /admin/login', async ({ page }) => {
    await mock.on('POST', '/admin/auth/refresh', { status: 401, body: { error: { code: 'unauthorized', message: 'x' } } });
    await page.goto('/admin');
    await page.waitForURL('**/admin/login**');
  });

  test('/admin is noindex and no-store', async ({ page }) => {
    const res = await page.goto('/admin/login');
    expect(res?.headers()['x-robots-tag']).toBe('noindex, nofollow');
    expect(res?.headers()['cache-control']).toContain('no-store');
  });

  test('login failure shows one message; success lands on /admin with stats and 25 rows', async ({ page }) => {
    await mock.on('POST', '/admin/auth/login', { status: 401, body: { error: { code: 'invalid_credentials', message: 'x' } } });
    await page.goto('/admin/login');
    await settle(page);
    await page.getByLabel('الإيميل').fill('owner@example.com');
    await page.getByLabel('كلمة السر').fill('pw-pw-pw-pw');
    await page.getByLabel(/كود التحقق/).fill('123456');
    await page.getByRole('button', { name: 'ادخل' }).click();
    // Next's route announcer is also role="alert"; the strict locator still proves the form shows exactly one message.
    await expect(page.locator('[role="alert"]:not(#__next-route-announcer__)')).toHaveText('بيانات الدخول غلط');

    await signedIn();
    await mock.on('POST', '/admin/auth/login', { body: { accessToken: token(), admin: { id: 'a1', email: 'owner@example.com' } } });
    await page.getByRole('button', { name: 'ادخل' }).click();
    await page.waitForURL('**/admin');
    await expect(page.getByText('321')).toBeVisible();
    await expect(page.locator('tbody tr')).toHaveCount(25);
    await expect(page.getByRole('button', { name: 'صفحة 2' })).toBeVisible();
  });

  test('typing sami requests ?q=sami (debounced)', async ({ page }) => {
    await signedIn();
    await page.goto('/admin');
    await expect(page.locator('tbody tr')).toHaveCount(25);
    await page.getByLabel('بحث').pressSequentially('sami', { delay: 30 });
    await expect.poll(async () => (await mock.calls()).some((c) => c.path.includes('/admin/tenants?q=sami'))).toBe(true);
    const qs = (await mock.calls()).filter((c) => c.path.startsWith('/admin/tenants?'));
    expect(qs.every((c) => !/q=s(a(m)?)?(&|$)/.test(c.path))).toBe(true);
    await expect(page).toHaveURL(/\/admin\?q=sami/);
  });

  test('suspend with a reason posts {status, reason}; the pill changes', async ({ page }) => {
    await signedIn();
    await mock.on('POST', `/admin/tenants/${TENANT_ID}/status`, { body: { id: TENANT_ID, status: 'suspended' } });
    await page.goto(`/admin/tenants/${TENANT_ID}`);
    await expect(page.getByTestId('status-pill')).toHaveText('نشط');
    await page.getByRole('button', { name: 'إيقاف', exact: true }).click();
    const dlg = page.getByRole('dialog');
    await expect(dlg.getByRole('button', { name: 'أوقف' })).toBeDisabled();
    await dlg.getByLabel(/السبب/).fill('اختبار');
    await dlg.getByRole('button', { name: 'أوقف' }).click();
    await expect(page.getByTestId('status-pill')).toHaveText('موقوف');
    const post = (await mock.calls()).find((c) => c.method === 'POST' && c.path.endsWith('/status'));
    expect(post?.body).toEqual({ status: 'suspended', reason: 'اختبار' });
    expect(post?.headers['x-mudarris-csrf']).toBe('1');
  });

  test('audit data is collapsed; load more sends before= verbatim', async ({ page }) => {
    await signedIn();
    await page.goto(`/admin/tenants/${TENANT_ID}`);
    await expect(page.getByText('student.created.1')).toBeVisible();
    await expect(page.getByText('سر الطالب')).toHaveCount(0);
    await page.getByRole('button', { name: 'عرض التفاصيل' }).first().click();
    await expect(page.getByText('سر الطالب')).toBeVisible();
    await page.getByRole('button', { name: 'تحميل المزيد' }).click();
    await expect
      .poll(async () => (await mock.calls()).some((c) => c.path.includes('before=2026-12-01T10%3A00%3A00.123456Z~aaaaaaaa-0000-4000-8000-000000000002')))
      .toBe(true);
  });
});
