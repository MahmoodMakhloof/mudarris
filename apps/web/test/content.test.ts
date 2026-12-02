// @vitest-environment jsdom
import { cleanup, render, screen } from '@testing-library/react';
import { createElement } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { home } from '@/content/home';
import { privacy, terms } from '@/content/legal';
import { pricing } from '@/content/pricing';
import PricingPage from '@/app/(marketing)/pricing/page';
import { PricingView } from '@/components/marketing/PricingView';
import { LegalDoc } from '@/components/marketing/LegalDoc';
import { DownloadCards } from '@/components/marketing/DownloadCards';
import robots from '@/app/robots';

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
  vi.unstubAllEnvs();
});

// Keys whose values are identifiers, not copy (an icon name picked by the component).
const NON_COPY_KEYS = new Set(['icon']);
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
    expect(Object.keys(home)).toEqual(['hero', 'pillars', 'features', 'steps', 'familyShowcase', 'trust', 'faq', 'finalCta']);
  });

  it('uses the approved hero and pillar copy', () => {
    expect(home.hero.title).toBe('إدارة دروسك… بفخامة تليق بيك');
    expect(home.hero.subtitle).toBe('حضور بالـQR، فواتير ودفعات جزئية، امتحانات على شبكة السنتر، وتطبيق لولي الأمر باسمك وشعارك.');
    expect(home.hero.primaryCta).toBe('ابدأ مجاناً');
    expect(home.hero.demoCta).toBe('شوف صفحة مدرس');
    expect(home.pillars.items.map((p) => p.title)).toEqual(['فلوسك مضبوطة', 'وقتك محفوظ', 'صورتك قدّام أولياء الأمور']);
    expect(home.features.items).toHaveLength(6);
    expect(home.steps.items).toHaveLength(3);
  });

  it('trust says one teacher never sees another teacher’s data', () => {
    expect(strings(home.trust).some((s) => s.value.includes('مدرس تاني'))).toBe(true);
  });

  it('every string is non-empty and Arabic (Latin only for QR, MUDARRIS, LAN)', () => {
    const all = strings(home);
    expect(all.length).toBeGreaterThan(40);
    const bad = all.filter(({ value }) => {
      if (value.trim() === '') return true;
      const stripped = LATIN_ALLOWED.reduce((s, w) => s.replaceAll(w, ''), value);
      return /[A-Za-z]/.test(stripped);
    });
    expect(bad).toEqual([]);
  });
});

describe('pricing', () => {
  it('is unpublished with no trial length and no plans yet', () => {
    expect(pricing.published).toBe(false);
    expect(pricing.trialDays).toBeNull();
    expect(pricing.plans).toEqual([]);
  });

  it('the page shows the coming-soon block with sign-up and contact links', () => {
    render(createElement(PricingPage));
    expect(screen.getByText('الأسعار هتتعلن قريب — ابدأ دلوقتي مجاناً')).toBeTruthy();
    // unpublished: the lead must not promise a single-plan shape
    expect(screen.getByText(pricing.leadSoon)).toBeTruthy();
    expect(screen.queryByText(pricing.lead)).toBeNull();
    expect(screen.getByRole('link', { name: 'ابدأ مجاناً' }).getAttribute('href')).toBe('/signup');
    expect(screen.getByRole('link', { name: pricing.contact.label }).getAttribute('href')).toBe(pricing.contact.href);
  });

  it('published plans render cards with gold prices and no coming-soon text', () => {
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
    expect(container.querySelector('.md-gold-number')?.textContent).toBe('1,500');
    expect(screen.queryByText('الأسعار هتتعلن قريب — ابدأ دلوقتي مجاناً')).toBeNull();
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
