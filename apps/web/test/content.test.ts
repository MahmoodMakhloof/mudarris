// @vitest-environment jsdom
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { cleanup, fireEvent, render, screen, within } from '@testing-library/react';
import { createElement } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { attendanceDemo, featurePages, featurePagesCopy } from '@/content/features';
import { home } from '@/content/home';
import { privacy, terms } from '@/content/legal';
import { pricing } from '@/content/pricing';
import PricingPage from '@/app/(marketing)/pricing/page';
import { AttendanceDemo } from '@/components/marketing/AttendanceDemo';
import { PricingView } from '@/components/marketing/PricingView';
import { LegalDoc } from '@/components/marketing/LegalDoc';
import { DownloadCards } from '@/components/marketing/DownloadCards';
import { appJsonLd, faqJsonLd, graph, organizationJsonLd } from '@/lib/jsonld';
import { marketingMetadata } from '@/lib/site';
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
    expect(Object.keys(home)).toEqual(['hero', 'day', 'setup', 'trust', 'faq', 'finalCta']);
  });

  it('says what the product is in the first two lines', () => {
    expect(home.hero.title).toBe('يوم السنتر كله على موبايلك');
    for (const w of ['الدروس الخصوصية', 'السنتر', 'الحضور', 'الفلوس', 'الامتحانات', 'ولي الأمر']) expect(home.hero.subtitle).toContain(w);
    expect(home.hero.primaryCta).toBe('ابدأ مجاناً');
    expect(home.setup.demoCta).toBe('شوف صفحة مدرس');
    expect(home.setup.steps).toHaveLength(3);
  });

  it('the day runs forward, one hour per scene, and leads to every feature page in that page’s colour', () => {
    const { scenes } = home.day;
    const minutes = scenes.map((s) => s.time.split(':').reduce((h, m) => h * 60 + Number(m), 0));
    expect(minutes).toEqual([...minutes].sort((a, b) => a - b));
    expect(new Set(scenes.map((s) => s.id)).size).toBe(scenes.length);
    const linked = scenes.flatMap((s) => (s.more ? [[s.more.href, s.accent]] : []));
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
    fireEvent.click(screen.getByRole('button', { name: attendanceDemo.allPresent }));
    expect(counts()).toEqual(['4', '1', '0', '0']);
    fireEvent.click(screen.getByRole('button', { name: attendanceDemo.reset }));
    expect(counts()).toEqual(['0', '0', '0', '5']);
  });
});

describe('pricing', () => {
  it('stays unpublished until the owner confirms the numbers', () => {
    expect(pricing.published).toBe(false);
  });

  it('the prepared plans and trial length equal the API catalogue (apps/api/src/billing/plans.ts)', () => {
    const src = readFileSync(join(__dirname, '../../api/src/billing/plans.ts'), 'utf8');
    const catalogue = [...src.matchAll(/^\s+(\w+): \{ nameAr: '([^']+)', priceMonthEgp: '(\d+)\.00', priceYearEgp: '(\d+)\.00', maxStudents: (null|\d+), maxAssistants: (\d+) \}/gm)].map(
      (m) => ({ key: m[1], name: m[2], priceEgpMonthly: Number(m[3]), priceEgpYearly: Number(m[4]), limits: { students: m[5] === 'null' ? null : Number(m[5]), assistants: Number(m[6]) } }),
    );
    expect(catalogue.map((p) => p.key)).toEqual(['basic', 'pro', 'center']);
    expect(pricing.plans.map(({ key, name, priceEgpMonthly, priceEgpYearly, limits }) => ({ key, name, priceEgpMonthly, priceEgpYearly, limits }))).toEqual(catalogue);
    expect(pricing.trialDays).toBe(Number(/TRIAL_DAYS = (\d+)/.exec(src)![1]));
    // the trial runs with Pro limits: that is the plan the page recommends
    expect(pricing.plans.filter((p) => p.recommended).map((p) => p.key)).toEqual(['pro']);
  });

  it('once published, the real plans render: three cards, yearly prices, Arabic counts, one recommended', () => {
    const { container } = render(createElement(PricingView, { pricing: { ...pricing, published: true } }));
    expect(screen.getAllByRole('heading', { level: 2 }).map((h) => h.textContent)).toEqual(['أساسي', 'محترف', 'سنتر', 'في كل الباقات']);
    expect([...container.querySelectorAll('.md-key-number')].map((n) => n.textContent)).toEqual(['199', '399', '699']);
    for (const t of ['أو 1,990 ج في السنة · شهرين هدية', 'أو 3,990 ج في السنة · شهرين هدية', 'أو 6,990 ج في السنة · شهرين هدية']) expect(screen.getByText(t)).toBeTruthy();
    for (const t of ['لحد 120 طالب', 'لحد 400 طالب', 'طلاب من غير حد', 'مساعد واحد', '5 مساعدين', '15 مساعد']) expect(screen.getByText(t)).toBeTruthy();
    expect(screen.getByText('30 يوم تجربة مجانية')).toBeTruthy();
    expect(screen.getByText(pricing.trialNote!)).toBeTruthy();
    expect(container.querySelectorAll('[data-recommended]')).toHaveLength(1);
    expect(container.querySelector('[data-recommended]')?.textContent).toContain('محترف');
    expect(screen.getByText(pricing.lead)).toBeTruthy();
    expect(screen.queryByText(pricing.comingSoon.body)).toBeNull();
    // every card leads to sign-up
    expect(screen.getAllByRole('link', { name: 'ابدأ مجاناً' }).map((a) => a.getAttribute('href'))).toEqual(['/signup', '/signup', '/signup']);
  });

  it('the page shows the coming-soon block with sign-up and contact links', () => {
    render(createElement(PricingPage));
    expect(screen.getByRole('heading', { level: 1, name: 'الأسعار هتتعلن قريب. ابدأ دلوقتي مجاناً' })).toBeTruthy();
    // unpublished: nothing on the page may promise plans or their shape
    for (const t of [pricing.lead, pricing.included!.title]) expect(screen.queryByText(t)).toBeNull();
    expect(within(screen.getByRole('main')).getByRole('link', { name: 'ابدأ مجاناً' }).getAttribute('href')).toBe('/signup');
    expect(screen.getByRole('link', { name: pricing.contact.label }).getAttribute('href')).toBe(pricing.contact.href);
  });

  it('published plans render cards with prices and no coming-soon text', () => {
    const { container } = render(
      createElement(PricingView, {
        pricing: {
          ...pricing,
          published: true,
          trialDays: 14,
          plans: [{ key: 'solo', name: 'المدرس', priceEgpMonthly: 1500, highlights: ['مساعدين اتنين'], limits: { students: null, assistants: 2 } }],
        },
      }),
    );
    expect(screen.getByRole('heading', { name: 'المدرس' })).toBeTruthy();
    expect(container.querySelector('.md-key-number')?.textContent).toBe('1,500');
    expect(screen.queryByText(pricing.comingSoon.title)).toBeNull();
  });
});

describe('legal drafts', () => {
  it('privacy and terms are marked drafts with sections', () => {
    for (const doc of [privacy, terms]) {
      expect(doc.draft).toBe(true);
      expect(doc.sections.length).toBeGreaterThan(0);
    }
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
    expect(rule.disallow).toEqual(['/dashboard', '/admin', '/web-api', '/reset-password']);
    expect(r.sitemap).toBe('https://example.test/sitemap.xml');
  });
});
