// @vitest-environment jsdom
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { cleanup, fireEvent, render, screen, within } from '@testing-library/react';
import { createElement } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { attendanceDemo, featurePages, featurePagesCopy } from '@/content/features';
import { home } from '@/content/home';
import { operator, privacy, terms } from '@/content/legal';
import { pricing, type SitePlan, type SitePricing } from '@/content/pricing';
import { AttendanceDemo } from '@/components/marketing/AttendanceDemo';
import { PricingView } from '@/components/marketing/PricingView';
import { LegalDoc } from '@/components/marketing/LegalDoc';
import { DownloadCards } from '@/components/marketing/DownloadCards';
import { appJsonLd, faqJsonLd, graph, organizationJsonLd } from '@/lib/jsonld';
import { assistantsLabel, studentsLabel, yearlyGift } from '@/lib/plan-labels';
import { marketingMetadata } from '@/lib/site';
import { PRICING_TAG, sitePricing } from '@/lib/site-pricing';
import robots from '@/app/robots';

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
  vi.unstubAllEnvs();
});

// Keys whose values are identifiers, not copy (an icon name picked by the component).
const NON_COPY_KEYS = new Set(['icon', 'accent', 'scene', 'id', 'state', 'shot', 'href', 'slug']);
const LATIN_ALLOWED = ['QR', 'MUDARRIS', 'LAN'];

function strings(v: unknown, path = 'home'): { path: string; value: string }[] {
  if (typeof v === 'string') return [{ path, value: v }];
  if (Array.isArray(v)) return v.flatMap((x, i) => strings(x, `${path}[${i}]`));
  if (v && typeof v === 'object')
    return Object.entries(v).flatMap(([k, x]) => (NON_COPY_KEYS.has(k) ? [] : strings(x, `${path}.${k}`)));
  return [];
}

describe('home copy', () => {
  it('has every section, in page order', () => {
    expect(Object.keys(home)).toEqual(['hero', 'day', 'setup', 'page', 'trust', 'faq', 'finalCta']);
  });

  it('says what the product is in the first two lines', () => {
    expect(home.hero.title).toBe('يومك في السنتر على موبايلك');
    for (const w of ['الدروس الخصوصية', 'للمدرس ومساعدينه', 'الحضور', 'الفلوس', 'الامتحانات', 'ولي الأمر']) expect(home.hero.subtitle).toContain(w);
    expect(home.hero.primaryCta).toBe('ابدأ مجاناً');
    expect(home.setup.demoCta).toBe('شوف صفحة مدرس');
    expect(home.setup.steps).toHaveLength(3);
  });

  it('the day runs forward, one hour per scene; with the band of his own page it leads to every feature page in that page’s colour', () => {
    const { scenes } = home.day;
    const minutes = scenes.map((s) => s.time.split(':').reduce((h, m) => h * 60 + Number(m), 0));
    expect(minutes).toEqual([...minutes].sort((a, b) => a - b));
    expect(new Set(scenes.map((s) => s.id)).size).toBe(scenes.length);
    const linked = [...scenes, home.page].flatMap((s) => (s.more ? [[s.more.href, s.accent]] : []));
    expect(linked).toEqual(featurePages.map((f) => [`/features/${f.slug}`, f.accent]));
  });

  it('the made-up numbers of the day agree with each other', () => {
    const { payment, exam, absence } = home.day;
    expect(payment.collect).toContain(String(payment.total - payment.paid));
    expect(payment.invoice).toContain(String(payment.total));
    const marks = exam.students.map((s) => s.mark);
    expect(marks).toEqual([...marks].sort((a, b) => b - a));
    // the student who is away is the one the notice names
    expect(absence.note.title).toContain(absence.students.find((s) => s.state === 'absent')!.name.split(' ')[0]);
  });

  it('trust says one teacher never sees another teacher’s data', () => {
    expect(strings(home.trust).some((s) => s.value.includes('مدرس تاني'))).toBe(true);
  });

  it('says it is one teacher’s account before a centre with several teachers subscribes', () => {
    const several = home.faq.items.find((f) => f.q.includes('كذا مدرس'));
    expect(several?.a).toContain('لمدرس واحد ومساعدينه');
    expect(pricing.lead).toContain('لمدرس واحد ومساعدينه');
  });

  it('every string is non-empty and Arabic (Latin only for QR, MUDARRIS, LAN)', () => {
    const all = [...strings(home), ...strings(featurePages, 'features'), ...strings(featurePagesCopy, 'copy'), ...strings(attendanceDemo, 'demo')];
    expect(all.length).toBeGreaterThan(100);
    const bad = all.filter(({ value }) => {
      if (value.trim() === '') return true;
      const stripped = LATIN_ALLOWED.reduce((s, w) => s.replaceAll(w, ''), value);
      return /[A-Za-z]/.test(stripped);
    });
    expect(bad).toEqual([]);
  });
});

describe('feature pages', () => {
  it('each has its own title, description and heading, sized for a search result', () => {
    for (const key of ['slug', 'metaTitle', 'description', 'title'] as const) expect(new Set(featurePages.map((f) => f[key])).size).toBe(featurePages.length);
    for (const f of featurePages) {
      expect(f.metaTitle.length).toBeLessThanOrEqual(50);
      expect(f.description.length).toBeGreaterThan(70);
      expect(f.description.length).toBeLessThanOrEqual(160);
    }
  });

  it('home and each of them has its own picture for shared links', () => {
    for (const name of ['home', ...featurePages.map((f) => f.slug)]) {
      const image = marketingMetadata({ title: 't', description: 'd', path: '/', share: name }).openGraph?.images as { url: string }[];
      expect(existsSync(join(__dirname, '../public', image[0].url)), name).toBe(true);
    }
  });

  it('every picture the copy names is in public/app', () => {
    for (const shot of ['home', 'family-home', 'groups', ...featurePages.map((f) => f.shot)])
      expect(existsSync(join(__dirname, `../public/app/${shot}.webp`)), shot).toBe(true);
  });
});

describe('structured data', () => {
  it('says only what the page says: no rating, no price', () => {
    const json = JSON.stringify(graph(organizationJsonLd('https://x.test'), appJsonLd('https://x.test', home.hero.subtitle), faqJsonLd(home.faq.items)));
    expect(json).not.toMatch(/aggregateRating|"review"|"offers"|"price"/);
    expect(json).toContain('"@type":"FAQPage"');
    expect(json).toContain(home.faq.items[0].q);
  });
});

describe('attendance demo', () => {
  it('marks, unmarks and marks the rest, and the counts follow', () => {
    const { container } = render(createElement(AttendanceDemo, { live: attendanceDemo }));
    const counts = () => [...container.querySelectorAll('.md-key-number')].map((n) => n.textContent);
    expect(counts()).toEqual(['1', '0', '0', '4']);
    fireEvent.click(within(screen.getByRole('group', { name: 'مريم خالد' })).getByRole('button', { name: 'متأخر' }));
    expect(counts()).toEqual(['1', '1', '0', '3']);
    fireEvent.click(screen.getByRole('button', { name: attendanceDemo.restAbsent }));
    expect(counts()).toEqual(['1', '1', '3', '0']);
    fireEvent.click(screen.getByRole('button', { name: attendanceDemo.reset }));
    expect(counts()).toEqual(['0', '0', '0', '5']);
    fireEvent.click(screen.getByRole('button', { name: attendanceDemo.restPresent }));
    expect(counts()).toEqual(['5', '0', '0', '0']);
  });
});

const plan = (o: Partial<SitePlan>): SitePlan => ({ code: 'pro', name: 'محترف', tagline: '', recommended: false, priceMonthEgp: '399.00', priceYearEgp: '3990.00', students: 400, assistants: 5, ...o });
const site = (o: Partial<SitePricing> = {}): SitePricing => ({
  published: true,
  trial: { days: 30, planName: 'محترف' },
  plans: [
    plan({ code: 'basic', name: 'أساسي', tagline: 'للمدرس اللي شغال لوحده', priceMonthEgp: '199.00', priceYearEgp: '1990.00', students: 120, assistants: 1 }),
    plan({ recommended: true }),
    plan({ code: 'center', name: 'خبير', priceMonthEgp: '699.00', priceYearEgp: '6990.00', students: null, assistants: 15 }),
  ],
  ...o,
});
const showPricing = (data: SitePricing | null) => render(createElement(PricingView, { data }));

describe('pricing', () => {
  it('the switch on: one card per plan with its prices, yearly gift and limits, one recommended', () => {
    const { container } = showPricing(site());
    expect(screen.getAllByRole('heading', { level: 2 }).map((h) => h.textContent)).toEqual(['أساسي', 'محترف', 'خبير', 'في كل الباقات']);
    expect([...container.querySelectorAll('.md-key-number')].map((n) => n.textContent)).toEqual(['199', '399', '699']);
    for (const t of ['أو 1,990 ج في السنة، شهرين هدية', 'أو 3,990 ج في السنة، شهرين هدية', 'أو 6,990 ج في السنة، شهرين هدية']) expect(screen.getByText(t)).toBeTruthy();
    for (const t of ['لحد 120 طالب', 'لحد 400 طالب', 'طلاب من غير حد', 'مساعد واحد', '5 مساعدين', '15 مساعد', 'للمدرس اللي شغال لوحده']) expect(screen.getByText(t)).toBeTruthy();
    expect(screen.getByText('30 يوم تجربة مجانية')).toBeTruthy();
    expect(screen.getByText('بحدود باقة «محترف»، ومن غير كارت.')).toBeTruthy();
    expect(container.querySelectorAll('[data-recommended]')).toHaveLength(1);
    expect(container.querySelector('[data-recommended]')?.textContent).toContain('محترف');
    expect(screen.getByText(pricing.lead)).toBeTruthy();
    expect(screen.queryByText(pricing.comingSoon.body)).toBeNull();
    // every card leads to sign-up
    expect(screen.getAllByRole('link', { name: 'ابدأ مجاناً' }).map((a) => a.getAttribute('href'))).toEqual(['/signup', '/signup', '/signup']);
  });

  it('shows what the admin set, whatever it is: piastres, no yearly gift, no assistants, a hidden trial plan', () => {
    const { container } = showPricing(site({ trial: { days: 7, planName: null }, plans: [plan({ code: 'p1', name: 'المدرس', priceMonthEgp: '1499.50', priceYearEgp: '17994.00', assistants: 0 })] }));
    expect(container.querySelector('.md-key-number')?.textContent).toBe('1,499.50');
    expect(screen.getByText('أو 17,994 ج في السنة')).toBeTruthy();
    expect(screen.getByText('من غير مساعدين')).toBeTruthy();
    expect(screen.getByText('7 أيام تجربة مجانية')).toBeTruthy();
    expect(screen.getByText('من غير كارت.')).toBeTruthy();
    expect(screen.queryByText(pricing.plan.recommended)).toBeNull();
  });

  it('the switch off (or no plan on sale): coming soon, and nothing that promises plans or their shape', () => {
    for (const data of [site({ published: false }), site({ plans: [] })]) {
      showPricing(data);
      expect(screen.getByRole('heading', { level: 1, name: 'الأسعار هتتعلن قريب. ابدأ دلوقتي مجاناً' })).toBeTruthy();
      for (const t of [pricing.lead, pricing.included.title, 'أساسي', '199']) expect(screen.queryByText(t)).toBeNull();
      expect(screen.getByRole('link', { name: 'ابدأ مجاناً' }).getAttribute('href')).toBe('/signup');
      expect(screen.getByRole('link', { name: pricing.contact.label }).getAttribute('href')).toBe(pricing.contact.href);
      cleanup();
    }
  });

  it('the API down: says the plans could not be shown, never that prices are not announced yet', () => {
    showPricing(null);
    expect(screen.getByText(pricing.unavailable.body)).toBeTruthy();
    expect(screen.queryByText(pricing.comingSoon.title)).toBeNull();
    expect(screen.getByRole('link', { name: 'ابدأ مجاناً' }).getAttribute('href')).toBe('/signup');
  });

  it('the page reads the public plans, and gives null instead of failing', async () => {
    const answer = {
      plans: [{ code: 'p1a2b3c4d', nameAr: 'المدرس', tagline: 'سطر', recommended: true, priceMonthEgp: '250.00', priceYearEgp: '2500.00', maxStudents: 200, maxAssistants: 2 }],
      trial: { days: 14, planName: 'المدرس' },
      pricesPublic: true,
    };
    const f = vi.fn(async (_u: string, _i?: RequestInit) => new Response(JSON.stringify(answer), { status: 200 }));
    vi.stubGlobal('fetch', f);
    expect(await sitePricing()).toEqual({
      published: true,
      trial: { days: 14, planName: 'المدرس' },
      plans: [{ code: 'p1a2b3c4d', name: 'المدرس', tagline: 'سطر', recommended: true, priceMonthEgp: '250.00', priceYearEgp: '2500.00', students: 200, assistants: 2 }],
    });
    expect(String(f.mock.calls[0]![0])).toMatch(/\/billing\/plans$/);
    expect(f.mock.calls[0]![1]).toMatchObject({ next: { revalidate: 300, tags: [PRICING_TAG] } });
    vi.stubGlobal('fetch', vi.fn(async () => { throw new Error('down'); }));
    expect(await sitePricing()).toBeNull();
  });
});

describe('plan labels', () => {
  it('the yearly gift is whole free months, or the pounds saved, or nothing', () => {
    expect(yearlyGift('199.00', '1990.00')).toBe('شهرين هدية');
    expect(yearlyGift('199.00', '2189.00')).toBe('شهر هدية');
    expect(yearlyGift('100', '800')).toBe('4 شهور هدية');
    expect(yearlyGift('99.50', '995.00')).toBe('شهرين هدية');
    expect(yearlyGift('249', '2499')).toBe('بتوفّر 489 ج');
    expect(yearlyGift('249', '2988')).toBeNull();
    expect(yearlyGift('0', '0')).toBeNull();
  });
  it('counts read as Arabic does', () => {
    expect([1, 2, 5, 10, 11, 1000, null].map(studentsLabel)).toEqual(['طالب واحد', 'طالبين اتنين', 'لحد 5 طلاب', 'لحد 10 طلاب', 'لحد 11 طالب', 'لحد 1,000 طالب', 'طلاب من غير حد']);
    expect([0, 1, 2, 3, 10, 11].map(assistantsLabel)).toEqual(['من غير مساعدين', 'مساعد واحد', 'مساعدين اتنين', '3 مساعدين', '10 مساعدين', '11 مساعد']);
  });
});

describe('legal pages', () => {
  const read = (path: string) => readFileSync(join(__dirname, '../../..', path), 'utf8');
  const says = (doc: typeof privacy) => doc.sections.flatMap((s) => s.body).join('\n');

  it('are drafts until who runs the platform and where the server is are written', () => {
    for (const doc of [privacy, terms]) expect(doc.draft || Object.values(operator).every((v) => v.length > 1)).toBe(true);
    if (privacy.draft) expect(says(privacy)).toContain('هيتكتب هنا قبل الإطلاق');
  });

  it('give the numbers the system works by', () => {
    // Notifications, and the week that the last backup with somebody in it goes.
    const days = /prune_notifications', new Date\(now\.getTime\(\) - (\d+) \* DAY_MS/.exec(read('apps/api/src/jobs/retention.job.ts'))?.[1];
    const weeks = /--keep-weekly (\d+)/.exec(read('deploy/backup/backup.sh'))?.[1];
    expect(says(privacy)).toContain(`بعد ${days} يوم`);
    expect(says(privacy).match(new RegExp(`خلال ${weeks} أسابيع`, 'g'))).toHaveLength(2);
  });

  it('say how to be erased at an address of its own, by the names the app uses', () => {
    const erase = privacy.sections.find((s) => s.id === 'erase');
    const page = read('apps/teacher/lib/features/settings/data_page.dart');
    for (const name of ['بياناتك', 'اطلب مسح الحساب']) {
      expect(page).toContain(`'${name}'`);
      expect(erase?.body[0]).toContain(`«${name}»`);
    }
    const { container } = render(createElement(LegalDoc, { doc: privacy }));
    expect(container.querySelector('#erase h2')?.textContent).toBe(erase?.title);
  });

  it('a draft renders the muted «مسودة» banner', () => {
    render(createElement(LegalDoc, { doc: privacy }));
    expect(screen.getByRole('note').textContent).toContain('مسودة');
    expect(screen.getByRole('heading', { level: 1, name: privacy.title })).toBeTruthy();
  });

  it('a final doc has no banner', () => {
    render(createElement(LegalDoc, { doc: { ...terms, draft: false } }));
    expect(screen.queryByRole('note')).toBeNull();
  });
});

describe('download cards', () => {
  it('a manifest with only the teacher app shows one download link and one «قريباً»', async () => {
    const f = vi.fn(async (_url: string) =>
      Response.json({
        teacher: { version: '1.0.0', file: 'mudarris-teacher-1.0.0.apk', sha256: 'a'.repeat(64), bytes: 25_400_000, updatedAt: '2026-12-01T00:00:00Z' },
      }),
    );
    vi.stubGlobal('fetch', f);
    render(createElement(DownloadCards));
    const link = await screen.findByRole('link', { name: /تحميل/ });
    expect(link.getAttribute('href')).toBe('/downloads/mudarris-teacher-1.0.0.apk');
    expect(screen.getAllByRole('link', { name: /تحميل/ })).toHaveLength(1);
    expect(screen.getAllByText('قريباً', { exact: true })).toHaveLength(1);
    expect(screen.getByText('24.2 ميجا')).toBeTruthy();
    expect(f.mock.calls[0][0]).toBe('/downloads/manifest.json');
  });

  it('an unsafe file name is treated as missing', async () => {
    vi.stubGlobal(
      'fetch',
      vi.fn(async () => Response.json({ family: { version: '1', file: '../x.apk', sha256: 'b'.repeat(64), bytes: 1, updatedAt: '2026-12-01' } })),
    );
    render(createElement(DownloadCards));
    expect(await screen.findAllByText('قريباً', { exact: true })).toHaveLength(2);
    expect(screen.queryByRole('link', { name: /تحميل/ })).toBeNull();
  });

  it('a missing manifest shows «قريباً» for both apps', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response('nope', { status: 404 })));
    render(createElement(DownloadCards));
    expect(await screen.findAllByText('قريباً', { exact: true })).toHaveLength(2);
  });
});

describe('robots', () => {
  it('disallows private areas and points at the sitemap', () => {
    vi.stubEnv('SITE_URL', 'https://example.test');
    const r = robots();
    const rule = Array.isArray(r.rules) ? r.rules[0] : r.rules;
    expect(rule.disallow).toEqual(['/dashboard', '/admin', '/web-api', '/reset-password', '/parent', '/consent']);
    expect(r.sitemap).toBe('https://example.test/sitemap.xml');
  });
});
