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

const billing = (o: object = {}) => ({
  subscription: { planCode: 'pro', interval: 'month', priceEgp: '399.00', status: 'trial', trialEndsAt: '2026-12-31T21:59:59.000Z', currentPeriodEnd: null, creditMonths: 0, paymentMethod: null, ...o },
  usage: { students: 40, assistants: 1 },
  payments: [],
});
const payment = { id: 'bbbbbbbb-0000-4000-8000-000000000001', tenantId: TENANT_ID, tenantName: 'معلم 0', kind: 'initial', planCode: 'pro', interval: 'month', amountEgp: '399.00', status: 'pending', method: null, createdAt: '2026-12-20T10:00:00.000Z', paidAt: null };
const referral = { id: 'cccccccc-0000-4000-8000-000000000001', referrerTenantId: TENANT_ID, referrerName: 'معلم 0', referredTenantId: '00000000-0000-4000-8000-000000000001', referredName: 'معلم 1', source: 'teacher', status: 'held_fraud', months: 0, createdAt: '2026-12-20T10:00:00.000Z', resolution: null };

async function signedIn() {
  await mock.on('POST', '/admin/auth/refresh', { body: { accessToken: token() } });
  await mock.on('GET', '/admin/stats', { body: { tenantsByStatus: { active: 7, trial: 2, past_due: 1, suspended: 0 }, signups7d: 4, signups30d: 15, activeStudentsTotal: 321 } });
  await mock.on('GET', '/admin/tenants', {
    body: { items: Array.from({ length: 25 }, (_, i) => row(i)), total: 60, page: 1 },
  });
  await mock.on('GET', `/admin/tenants/${TENANT_ID}`, { body: detail });
  await mock.on('GET', `/admin/billing/tenants/${TENANT_ID}`, { body: billing() });
  await mock.on('GET', '/admin/billing/settings', { body: { paymentsOpen: false } });
  await mock.on('GET', '/admin/metrics/mrr', { body: { mrrPiasters: '1234500', activeSubscriptions: 31, newMrr: '79800', churnedMrr: '19900' } });
  await mock.on('GET', '/admin/metrics/funnel', { body: { signups: 40, milestones: [{ key: 'group_created', count: 30 }], paid: 10 } });
  await mock.on('GET', '/admin/billing/due', { body: { due: [{ tenantId: TENANT_ID, tenantName: 'معلم 0', status: 'trial', planCode: 'pro', interval: 'month', priceEgp: '399.00', endsAt: '2026-12-20T10:00:00.000Z' }] } });
  await mock.on('GET', '/admin/billing/payments', { body: { payments: [payment] } });
  await mock.on('GET', '/admin/referrals', { body: { referrals: [referral] } });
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

  test('recording a cash payment sends the plan, the method and one payment id; the teacher becomes active', async ({ page }) => {
    await signedIn();
    await mock.on('POST', `/admin/tenants/${TENANT_ID}/record-payment`, { status: 409, body: { error: { code: 'plan_change_blocked', message: 'x' } } });
    await page.goto(`/admin/tenants/${TENANT_ID}`);
    const section = page.getByRole('region', { name: 'الاشتراك' });
    await expect(section.getByText('40 من 400')).toBeVisible();
    await section.getByRole('button', { name: 'تسجيل دفعة' }).click();
    const dlg = page.getByRole('dialog');
    await dlg.getByLabel('المدة').selectOption('year');
    await expect(dlg.getByText('المبلغ اللي هيتسجل: 3,990 ج')).toBeVisible();
    await expect(dlg.getByRole('button', { name: 'سجّل الدفعة' })).toBeDisabled();
    await dlg.getByLabel(/السبب/).fill('دفع كاش في السنتر');
    await dlg.getByRole('button', { name: 'سجّل الدفعة' }).click();
    // A refusal is told in words and the form stays as it was filled.
    await expect(dlg.getByRole('alert')).toHaveText('عدد الطلاب أو المساعدين أكبر من حدود الباقة دي.');

    await mock.on('POST', `/admin/tenants/${TENANT_ID}/record-payment`, { body: { outcome: 'recorded', status: 'active' } });
    await mock.on('GET', `/admin/billing/tenants/${TENANT_ID}`, { body: { ...billing({ status: 'active', interval: 'year', priceEgp: '3990.00', currentPeriodEnd: '2027-12-23T10:00:00.000Z' }), payments: [{ ...payment, status: 'success', method: 'cash', interval: 'year', amountEgp: '3990.00', paidAt: '2026-12-23T10:00:00.000Z' }] } });
    await dlg.getByRole('button', { name: 'سجّل الدفعة' }).click();
    await expect(page.getByRole('dialog')).toHaveCount(0);
    await expect(page.getByTestId('status-pill')).toHaveText('نشط');
    await expect(section.getByRole('row', { name: /كاش/ })).toContainText('3,990 ج');
    const posts = (await mock.calls()).filter((c) => c.path.endsWith('/record-payment')).map((c) => c.body as Record<string, string>);
    expect(posts).toHaveLength(2);
    expect(posts[1]).toEqual({ paymentId: expect.stringMatching(/^[0-9a-f-]{36}$/), planCode: 'pro', interval: 'year', method: 'cash', reason: 'دفع كاش في السنتر' });
    // Pressed again after a lost or refused answer: the same id, so the API can never record it twice.
    expect(posts[0].paymentId).toBe(posts[1].paymentId);
  });

  test('extending a trial needs days from 1 to 90', async ({ page }) => {
    await signedIn();
    await mock.on('POST', `/admin/tenants/${TENANT_ID}/extend-trial`, { body: { status: 'trial', trialEndsAt: '2027-01-14T21:59:59.000Z' } });
    await page.goto(`/admin/tenants/${TENANT_ID}`);
    await page.getByRole('button', { name: 'مدّ التجربة' }).click();
    const dlg = page.getByRole('dialog');
    await dlg.getByLabel(/السبب/).fill('طلب وقت زيادة');
    await dlg.getByLabel(/عدد الأيام/).fill('91');
    await expect(dlg.getByRole('button', { name: 'مدّ التجربة' })).toBeDisabled();
    await dlg.getByLabel(/عدد الأيام/).fill('10');
    await dlg.getByRole('button', { name: 'مدّ التجربة' }).click();
    await expect(page.getByRole('dialog')).toHaveCount(0);
    expect((await mock.calls()).find((c) => c.path.endsWith('/extend-trial'))?.body).toEqual({ days: 10, reason: 'طلب وقت زيادة' });
  });

  test('billing page: revenue, who to call, and a stuck payment asks the gateway before the admin decides', async ({ page }) => {
    await signedIn();
    const reconcile = `/admin/billing/payments/${payment.id}/reconcile`;
    await mock.on('POST', reconcile, { body: { outcome: 'unknown', paymentStatus: 'pending' } });
    await page.goto('/admin');
    await page.getByRole('link', { name: 'الاشتراكات والمدفوعات' }).click();
    await expect(page.getByRole('heading', { level: 1, name: 'الاشتراكات والمدفوعات' })).toBeVisible();
    await expect(page.getByRole('link', { name: 'الاشتراكات والمدفوعات' })).toHaveAttribute('aria-current', 'page');
    await expect(page.getByText('الدفع الأونلاين لسه مقفول')).toBeVisible();
    await expect(page.getByText('12,345 ج')).toBeVisible();
    await expect(page.getByText('(25%)')).toBeVisible();
    await page.getByRole('button', { name: 'راجع' }).click();
    const dlg = page.getByRole('dialog');
    await dlg.getByLabel(/السبب/).fill('المدرس بيقول إنه دفع');
    await dlg.getByRole('button', { name: 'اسأل بوابة الدفع' }).click();
    await dlg.getByLabel('النتيجة').selectOption('failed');
    await expect(dlg.getByRole('alert')).toHaveCount(0);
    await mock.on('POST', reconcile, { body: { outcome: 'applied', paymentStatus: 'failed' } });
    await dlg.getByRole('button', { name: 'سجّل النتيجة' }).click();
    await expect(page.getByRole('dialog')).toHaveCount(0);
    const posts = (await mock.calls()).filter((c) => c.path === reconcile).map((c) => c.body);
    expect(posts).toEqual([{ reason: 'المدرس بيقول إنه دفع' }, { resolution: 'failed', reason: 'المدرس بيقول إنه دفع' }]);
  });

  test('a held referral reward is rejected with a reason', async ({ page }) => {
    await signedIn();
    await mock.on('POST', `/admin/referrals/${referral.id}/resolve`, { body: { id: referral.id, decision: 'reject', status: 'held_fraud', months: 0 } });
    await page.goto('/admin/referrals');
    await page.getByRole('button', { name: 'راجع' }).click();
    const dlg = page.getByRole('dialog');
    await dlg.getByLabel('القرار').selectOption('reject');
    await dlg.getByLabel(/السبب/).fill('نفس رقم الموبايل');
    await mock.on('GET', '/admin/referrals', { body: { referrals: [{ ...referral, resolution: 'reject' }] } });
    await dlg.getByRole('button', { name: 'ارفض المكافأة' }).click();
    await expect(page.getByText('مرفوضة')).toBeVisible();
    await expect(page.getByRole('button', { name: 'راجع' })).toHaveCount(0);
    expect((await mock.calls()).find((c) => c.path.endsWith('/resolve'))?.body).toEqual({ decision: 'reject', reason: 'نفس رقم الموبايل' });
  });
});
