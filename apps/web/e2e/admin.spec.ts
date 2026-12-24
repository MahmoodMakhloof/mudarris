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
const STEPS = ['group_created', 'students_added', 'attendance_taken', 'invoices_issued', 'family_code_shared'];
const detail = {
  ...row(0), honorific: 'mister', ownerPhone: '01012345678', contactedAt: null, steps: STEPS, reached: STEPS, groupsActive: 3, studentsTotal: 40, familyDevices: 12, pendingRegistrations: 1, staff: [{ email: 't0@example.com', role: 'owner', status: 'active' }],
};
const newcomer = {
  id: TENANT_ID, displayName: 'سامي', honorific: 'mister', ownerEmail: 't0@example.com', ownerPhone: '01012345678', createdAt: '2026-12-20T10:00:00.000Z',
  lastActivityAt: '2026-12-21T10:00:00.000Z', contactedAt: null, reached: ['group_created'],
};
const auditItem = (n: number) => ({ id: `aaaaaaaa-0000-4000-8000-${String(n).padStart(12, '0')}`, createdAt: '2026-12-01T10:00:00.000Z', actorType: 'staff', actorId: null, action: `student.created.${n}`, entity: 'student', entityId: null, data: { name: 'سر الطالب' } });

const billing = (o: object = {}) => ({
  subscription: { planCode: 'pro', planName: 'محترف', limits: { maxStudents: 400, maxAssistants: 5 }, interval: 'month', priceEgp: '399.00', status: 'trial', trialEndsAt: '2026-12-31T21:59:59.000Z', currentPeriodEnd: null, creditMonths: 0, paymentMethod: null, ...o },
  usage: { students: 40, assistants: 1 },
  payments: [],
});
const payment = { id: 'bbbbbbbb-0000-4000-8000-000000000001', tenantId: TENANT_ID, tenantName: 'معلم 0', kind: 'initial', planName: 'محترف', interval: 'month', amountEgp: '399.00', status: 'pending', method: null, createdAt: '2026-12-20T10:00:00.000Z', paidAt: null };
const referral = { id: 'cccccccc-0000-4000-8000-000000000001', referrerTenantId: TENANT_ID, referrerName: 'معلم 0', referredTenantId: '00000000-0000-4000-8000-000000000001', referredName: 'معلم 1', source: 'teacher', status: 'held_fraud', months: 0, createdAt: '2026-12-20T10:00:00.000Z', resolution: null };

const plan = (o: object) => ({ tagline: '', recommended: false, visible: true, priceMonthEgp: '199.00', priceYearEgp: '1990.00', maxStudents: 120, maxAssistants: 1, teachers: { paying: 0, trial: 0, suspended: 0 }, ...o });
const pro = plan({ code: 'pro', nameAr: 'محترف', tagline: 'لأغلب المدرسين', recommended: true, priceMonthEgp: '399.00', priceYearEgp: '3990.00', maxStudents: 400, maxAssistants: 5, teachers: { paying: 12, trial: 4, suspended: 0 } });
const plans = [plan({ code: 'basic', nameAr: 'أساسي' }), pro, plan({ code: 'p0a1b2c3d', nameAr: 'سعر خاص', visible: false, priceMonthEgp: '1200.00', priceYearEgp: '12000.00', maxStudents: null, maxAssistants: 30 })];
const settings = { trialDays: 30, trialPlanCode: 'pro', pricesPublic: false };

async function signedIn() {
  await mock.on('POST', '/admin/auth/refresh', { body: { accessToken: token() } });
  await mock.on('GET', '/admin/stats', { body: { tenantsByStatus: { active: 7, trial: 2, past_due: 1, suspended: 0 }, signups7d: 4, signups30d: 15, activeStudentsTotal: 321 } });
  await mock.on('GET', '/admin/newcomers', { body: { steps: STEPS, items: [newcomer] } });
  await mock.on('GET', '/admin/tenants', {
    body: { items: Array.from({ length: 25 }, (_, i) => row(i)), total: 60, page: 1 },
  });
  await mock.on('GET', `/admin/tenants/${TENANT_ID}`, { body: detail });
  await mock.on('GET', `/admin/billing/tenants/${TENANT_ID}`, { body: billing() });
  await mock.on('GET', '/admin/billing/settings', { body: { paymentsOpen: false, ...settings } });
  await mock.on('GET', '/admin/plans', { body: { plans, history: [] } });
  await mock.on('GET', '/admin/metrics/mrr', { body: { mrrPiasters: '1234500', activeSubscriptions: 31, newMrr: '79800', churnedMrr: '19900' } });
  await mock.on('GET', '/admin/metrics/funnel', { body: { signups: 40, milestones: [{ key: 'group_created', count: 30 }], paid: 10 } });
  await mock.on('GET', '/admin/billing/due', { body: { due: [{ tenantId: TENANT_ID, tenantName: 'معلم 0', status: 'trial', planName: 'محترف', interval: 'month', priceEgp: '399.00', endsAt: '2026-12-20T10:00:00.000Z', honorific: 'mister', ownerEmail: 't0@example.com', ownerPhone: null, contactedAt: null }] } });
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

  test('a new teacher who stopped halfway is one tap from a message about his next step, and the tap is remembered', async ({ page }) => {
    await signedIn();
    await mock.on('POST', `/admin/tenants/${TENANT_ID}/contacted`, { body: { contactedAt: new Date().toISOString() } });
    await page.goto('/admin');
    const list = page.getByRole('region', { name: /مدرسين جداد/ });
    await expect(list.getByText('ناقص يضيف طلابه')).toBeVisible();
    const wa = list.getByRole('link', { name: 'واتساب لـمستر سامي' });
    const href = new URL((await wa.getAttribute('href'))!);
    expect(href.pathname).toBe('/201012345678');
    expect(href.searchParams.get('text')).toContain('إضافة قايمة طلاب');
    // The message itself opens at WhatsApp: only the note of it is ours.
    await page.context().route('https://wa.me/**', (r) => r.fulfill({ body: '' }));
    await wa.click();
    await expect(list.getByText(/^كلّمته/)).toBeVisible();
    expect((await mock.calls()).filter((c) => c.path.endsWith('/contacted'))).toHaveLength(1);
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

  test('a teacher who forgot the password: the admin makes a link, and it is gone when the dialog closes', async ({ page }) => {
    const link = 'https://mudarris.online/reset-password#token=abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQ';
    await signedIn();
    await mock.on('POST', `/admin/tenants/${TENANT_ID}/password-link`, { body: { email: 't0@example.com', link, expiresAt: '2026-12-25T10:00:00.000Z' } });
    await page.goto(`/admin/tenants/${TENANT_ID}`);
    await page.getByRole('button', { name: 'رابط كلمة سر جديدة' }).click();
    const dlg = page.getByRole('dialog');
    await dlg.getByRole('button', { name: 'اعمل الرابط' }).click();
    await expect(dlg.getByTestId('password-link')).toHaveText(link);
    await expect(dlg.getByRole('link', { name: 'ابعته واتساب' })).toHaveAttribute('href', new RegExp(`^https://wa\\.me/201012345678\\?text=.*${encodeURIComponent(link).slice(-20)}$`));
    await page.keyboard.press('Escape');
    await expect(dlg).toBeHidden();
    await page.getByRole('button', { name: 'رابط كلمة سر جديدة' }).click();
    await expect(dlg.getByTestId('password-link')).toHaveCount(0);
  });

  test('recording a cash payment sends the plan, the method and one payment id; the teacher becomes active', async ({ page }) => {
    await signedIn();
    await mock.on('POST', `/admin/tenants/${TENANT_ID}/record-payment`, { status: 409, body: { error: { code: 'plan_change_blocked', message: 'x' } } });
    await page.goto(`/admin/tenants/${TENANT_ID}`);
    const section = page.getByRole('region', { name: 'الاشتراك' });
    await expect(section.getByText('40 من 400')).toBeVisible();
    await section.getByRole('button', { name: 'تسجيل دفعة' }).click();
    const dlg = page.getByRole('dialog');
    // A hidden plan can be recorded too: that is a price agreed with one teacher.
    await expect(dlg.getByLabel('الباقة').getByRole('option')).toHaveText(['أساسي', 'محترف', 'سعر خاص (مخفية، 1,200 ج)']);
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

  test('plans: a new price with a reason; the year follows the month, and the pricing page is refreshed', async ({ page }) => {
    await signedIn();
    await mock.on('PUT', '/admin/plans/pro', { body: { ...pro, priceMonthEgp: '499.00', priceYearEgp: '4990.00' } });
    await page.goto('/admin');
    await page.getByRole('link', { name: 'الباقات', exact: true }).click();
    const card = page.getByRole('article', { name: 'باقة محترف' });
    await expect(card.getByText('12 مشترك، 4 في التجربة')).toBeVisible();
    await card.getByRole('button', { name: /تعديل/ }).click();
    const dlg = page.getByRole('dialog');
    // Typed as an Arabic keyboard types it.
    await dlg.getByLabel('سعر الشهر بالجنيه').fill('٤٩٩');
    await expect(dlg.getByLabel('سعر السنة بالجنيه')).toHaveValue('4990');
    await expect(dlg.getByText('شهرين هدية')).toBeVisible();
    await dlg.getByLabel(/السبب/).fill('السعر الجديد من يناير');
    await dlg.getByLabel('سعر السنة بالجنيه').fill('49900');
    await expect(dlg.getByText('من سعر شهر واحد لسعر 12 شهر')).toBeVisible();
    await expect(dlg.getByRole('button', { name: 'احفظ التعديل' })).toBeDisabled();
    await dlg.getByLabel('سعر السنة بالجنيه').fill('4990');
    const refreshed = page.waitForResponse((r) => r.url().endsWith('/web-api/revalidate/pricing'));
    await dlg.getByRole('button', { name: 'احفظ التعديل' }).click();
    await expect(page.getByRole('status').filter({ hasText: 'باقة محترف اتعدّلت' })).toBeVisible();
    expect((await refreshed).status()).toBe(200);
    expect((await mock.calls()).find((c) => c.method === 'PUT')?.body).toEqual({
      nameAr: 'محترف', tagline: 'لأغلب المدرسين', priceMonthEgp: '499', priceYearEgp: '4990', maxStudents: 400, maxAssistants: 5, recommended: true, visible: true, reason: 'السعر الجديد من يناير',
    });
  });

  test('plans: a limit below what teachers already use asks for a second yes', async ({ page }) => {
    await signedIn();
    await mock.on('PUT', '/admin/plans/pro', { status: 409, body: { error: { code: 'plan_limits_in_use', message: 'x', details: { teachers: 3 } } } });
    await page.goto('/admin/plans');
    await page.getByRole('button', { name: 'تعديل باقة محترف' }).click();
    const dlg = page.getByRole('dialog');
    await dlg.getByLabel('أقصى عدد طلاب').fill('300');
    await dlg.getByLabel(/السبب/).fill('تعديل الحدود');
    await dlg.getByRole('button', { name: 'احفظ التعديل' }).click();
    await expect(dlg.getByRole('alert')).toContainText('فيه 3 مدرسين عندهم أكتر من الحد الجديد');
    // Another number is another question: the yes given to the first one does not carry over.
    await dlg.getByLabel('أقصى عدد طلاب').fill('350');
    await expect(dlg.getByRole('alert')).toHaveCount(0);
    await dlg.getByRole('button', { name: 'احفظ التعديل' }).click();
    await mock.on('PUT', '/admin/plans/pro', { body: pro });
    await dlg.getByRole('button', { name: 'احفظ برضه' }).click();
    await expect(page.getByRole('dialog')).toHaveCount(0);
    const puts = (await mock.calls()).filter((c) => c.method === 'PUT').map((c) => c.body as { maxStudents: number; confirm?: boolean });
    expect(puts.map((b) => [b.maxStudents, b.confirm])).toEqual([[300, undefined], [350, undefined], [350, true]]);
  });

  test('plans: add one, hide one, change the trial, and show the prices on the website', async ({ page, request }) => {
    await signedIn();
    await mock.on('POST', '/admin/plans', { status: 201, body: pro });
    await mock.on('PUT', '/admin/plans/basic', { status: 409, body: { error: { code: 'last_visible_plan', message: 'x' } } });
    await mock.on('PUT', '/admin/billing/settings', { body: settings });
    await page.goto('/admin/plans');
    const dlg = page.getByRole('dialog');
    const refreshed = () => page.waitForResponse((r) => r.url().endsWith('/web-api/revalidate/pricing'));

    await page.getByRole('button', { name: 'باقة جديدة' }).click();
    await dlg.getByLabel('اسم الباقة').fill('أكاديمية');
    await dlg.getByLabel('سعر الشهر بالجنيه').fill('1,999.50');
    await dlg.getByLabel('سعر السنة بالجنيه').fill('19995');
    await dlg.getByLabel('من غير حد').check();
    await dlg.getByLabel('أقصى عدد مساعدين').fill('40');
    await dlg.getByLabel(/السبب/).fill('باقة للسناتر الكبيرة');
    const added = refreshed();
    await dlg.getByRole('button', { name: 'ضيف الباقة' }).click();
    await expect(page.getByRole('dialog')).toHaveCount(0);
    await added;

    await page.getByRole('button', { name: 'إخفاء باقة أساسي' }).click();
    await dlg.getByLabel(/السبب/).fill('مش هنبيعها تاني');
    await dlg.getByRole('button', { name: 'إخفاء' }).click();
    await expect(dlg.getByRole('alert')).toHaveText('دي آخر باقة ظاهرة. اعرض باقة تانية الأول عشان المدرسين يلاقوا حاجة يشتركوا فيها.');
    await dlg.getByRole('button', { name: 'إلغاء' }).click();

    await page.getByRole('button', { name: 'عدّل التجربة' }).click();
    await dlg.getByLabel(/عدد الأيام/).fill('6');
    await dlg.getByLabel(/السبب/).fill('تجربة أقصر');
    await expect(dlg.getByRole('button', { name: 'احفظ التعديل' })).toBeDisabled();
    await dlg.getByLabel(/عدد الأيام/).fill('14');
    await dlg.getByLabel('بحدود باقة').selectOption('basic');
    const changed = refreshed();
    await dlg.getByRole('button', { name: 'احفظ التعديل' }).click();
    await expect(page.getByRole('dialog')).toHaveCount(0);
    await changed;

    // What the website says before and right after the switch.
    const site = { plans: [{ code: 'pro', nameAr: 'محترف', tagline: '', recommended: true, priceMonthEgp: '399.00', priceYearEgp: '3990.00', maxStudents: 400, maxAssistants: 5 }], trial: { days: 30, planName: 'محترف' } };
    await mock.on('GET', '/billing/plans', { body: { ...site, pricesPublic: false } });
    const html = async () => (await request.get('/pricing')).text();
    expect(await html()).toContain('الأسعار هتتعلن قريب');
    await page.getByRole('button', { name: 'اعرض الأسعار' }).click();
    // The hidden plan is not in the list of what everybody will see.
    await expect(dlg.getByRole('listitem')).toHaveText(['أساسي: 199 ج في الشهر، 1,990 ج في السنة', 'محترف: 399 ج في الشهر، 3,990 ج في السنة']);
    await dlg.getByLabel(/السبب/).fill('الأسعار اتأكدت');
    await mock.on('GET', '/billing/plans', { body: { ...site, pricesPublic: true } });
    const shown = refreshed();
    await dlg.getByRole('button', { name: 'اعرض الأسعار' }).click();
    await shown;
    expect(await html()).toContain('أو 3,990 ج في السنة، شهرين هدية');

    const calls = (await mock.calls()).filter((c) => c.path.startsWith('/admin/') && ['POST', 'PUT'].includes(c.method) && !c.path.includes('auth')).map((c) => c.body);
    expect(calls).toEqual([
      { nameAr: 'أكاديمية', tagline: '', priceMonthEgp: '1999.50', priceYearEgp: '19995', maxStudents: null, maxAssistants: 40, recommended: false, visible: true, reason: 'باقة للسناتر الكبيرة' },
      { nameAr: 'أساسي', tagline: '', priceMonthEgp: '199.00', priceYearEgp: '1990.00', maxStudents: 120, maxAssistants: 1, recommended: false, visible: false, reason: 'مش هنبيعها تاني' },
      { trialDays: 14, trialPlanCode: 'basic', pricesPublic: false, reason: 'تجربة أقصر' },
      { ...settings, pricesPublic: true, reason: 'الأسعار اتأكدت' },
    ]);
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
