import { expect, test } from '@playwright/test';
import { mock } from './mock-api';

// ISR on /<slug> caches per slug; every scenario uses its own slug. No TURNSTILE_SITE_KEY in e2e: no widget.
const page = (slug: string, over: Record<string, unknown> = {}) => ({
  kind: 'page',
  slug,
  displayName: 'سامي',
  honorific: 'mister',
  gender: 'male',
  subjects: ['فيزياء'],
  gradesTaught: ['3rd_secondary'],
  slogan: null,
  bio: null,
  contactPhone: '01012345678',
  accent: 'blue',
  logoUrl: null,
  coverUrl: null,
  links: [],
  registrationOpen: true,
  schedule: [],
  updatedAt: '2026-11-30T10:00:00.000Z',
  ...over,
});

const groupId = '0192a6f0-0000-7000-8000-000000000001';
const form = {
  formToken: 'e2e-form-token',
  gradeYears: ['1st_secondary', '3rd_secondary'],
  exemptionReasons: [],
  turnstileSiteKeyRequired: false,
  consent: null,
  groups: [{ id: groupId, name: 'أ', subject: 'فيزياء', gradeYear: '3rd_secondary', isOnline: false, full: false, slots: [{ day: 'saturday', time: '16:00', durationMinutes: 90 }] }],
};

test.beforeEach(async () => {
  await mock.reset();
});

test.describe('registration page', () => {
  test('fills the form and posts once (formToken, website "") after the fill wait; shows the success card', async ({ page: p }) => {
    await mock.on('GET', '/public/t/reg-open', { body: page('reg-open') });
    await mock.on('GET', '/public/t/reg-open/registration-form', { body: form });
    await mock.on('POST', '/public/t/reg-open/registrations', { status: 202, body: { status: 'received' } });

    const res = await p.goto('/reg-open/register');
    expect(res?.status()).toBe(200);
    expect(res?.headers()['content-security-policy']).toContain('https://challenges.cloudflare.com');
    await expect(p.locator('h1')).toHaveText('التسجيل مع مستر سامي');
    await p.getByLabel('اسم الطالب رباعي').fill('يوسف أحمد محمد علي');
    await p.getByLabel('السنة الدراسية').selectOption('3rd_secondary');
    await p.getByText('السبت', { exact: true }).click();
    await p.getByLabel('موبايل ولي الأمر').fill('+20 101 234 5678');
    await p.getByLabel('المنطقة').fill('مدينة نصر');
    await p.getByRole('button', { name: 'ابعت الطلب' }).click();
    await expect(p.getByText('مستر سامي هيتواصل معاك يأكد المجموعة والميعاد على 01012345678.')).toBeVisible({ timeout: 10_000 });

    const calls = await mock.calls();
    const gets = calls.filter((c) => c.method === 'GET' && c.path === '/public/t/reg-open/registration-form');
    const posts = calls.filter((c) => c.method === 'POST' && c.path === '/public/t/reg-open/registrations');
    expect(gets).toHaveLength(1);
    expect(posts).toHaveLength(1);
    expect(posts[0]!.body).toEqual({
      name: 'يوسف أحمد محمد علي',
      gradeYear: '3rd_secondary',
      phone: null,
      parentPhone: '01012345678',
      areaName: 'مدينة نصر',
      exemptionReason: null,
      groupId,
      formToken: 'e2e-form-token',
      website: '',
    });
  });

  test('a group pressed on the page is chosen in the form, with its grade', async ({ page: p }) => {
    const schedule = [{ ...form.groups[0]!, slots: [...form.groups[0]!.slots, { day: 'tuesday', time: '16:00', durationMinutes: 90 }] }];
    await mock.on('GET', '/public/t/reg-group', { body: page('reg-group', { schedule }) });
    await mock.on('GET', '/public/t/reg-group/registration-form', { body: { ...form, groups: schedule } });

    await p.goto('/reg-group');
    // The whole card is the link.
    await p.getByRole('listitem').filter({ hasText: 'السبت والتلات' }).click({ position: { x: 20, y: 20 } });
    await expect(p.locator('h1')).toHaveText('التسجيل مع مستر سامي');
    await expect(p.getByLabel('السنة الدراسية')).toHaveValue('3rd_secondary');
    await expect(p.locator(`input[value="${groupId}"]`)).toBeChecked();
  });

  test('registrationOpen:false shows the closed message and never asks for a form token', async ({ page: p }) => {
    await mock.on('GET', '/public/t/reg-closed', { body: page('reg-closed', { registrationOpen: false }) });
    await mock.on('GET', '/public/t/reg-closed/registration-form', { body: form });

    await p.goto('/reg-closed/register');
    await expect(p.getByText('التسجيل مقفول دلوقتي')).toBeVisible();
    await expect(p.locator('a[href="https://wa.me/201012345678"]')).toHaveCount(1);
    await expect(p.getByLabel('اسم الطالب رباعي')).toHaveCount(0);
    await p.waitForTimeout(500);
    const calls = await mock.calls();
    expect(calls.filter((c) => c.path.endsWith('/registration-form'))).toHaveLength(0);
  });

  test('a form route 404 (suspended tenant) shows the closed message', async ({ page: p }) => {
    await mock.on('GET', '/public/t/reg-susp', { body: page('reg-susp') });
    await p.goto('/reg-susp/register');
    await expect(p.getByText('التسجيل مقفول دلوقتي')).toBeVisible();
  });
});
