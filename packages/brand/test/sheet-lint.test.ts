// Task 10 + preflight C2: the HTML component sheet is token-driven (no hex, no
// network, logical CSS only, accessible images) and positively non-empty.
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { docsAssets } from '../scripts/sync-docs';

const repo = (p: string) => new URL(`../../../${p}`, import.meta.url);
const DOCS = 'docs/brand';
const pages = ['components.html', ...(existsSync(repo(`${DOCS}/screens`)) ? readdirSync(repo(`${DOCS}/screens`)).filter((f) => f.endsWith('.html')).map((f) => `screens/${f}`) : [])];
const read = (rel: string) => readFileSync(repo(`${DOCS}/${rel}`), 'utf8');

// Global Constraints RTL lint (CSS part).
const PHYSICAL = /margin-(left|right)|padding-(left|right)|text-align:\s*(left|right)|border-(left|right)|\b(left|right)\s*:|float:\s*(left|right)/;

describe('component sheet lint', () => {
  it('components.html exists', () => {
    expect(existsSync(repo(`${DOCS}/components.html`))).toBe(true);
  });

  for (const rel of pages) {
    describe(rel, () => {
      const html = existsSync(repo(`${DOCS}/${rel}`)) ? read(rel) : '';
      it('has no hex colour literal', () => expect(html).not.toMatch(/#[0-9a-fA-F]{3,8}\b/));
      it('has no http(s) URL', () => expect(html).not.toMatch(/https?:\/\//));
      it('uses logical CSS properties only', () => expect(html).not.toMatch(PHYSICAL));
      it('gives every <img> an alt', () => {
        const imgs = html.match(/<img\b[^>]*>/g) ?? [];
        for (const img of imgs) expect(img).toMatch(/\salt="[^"]+"/);
      });
    });
  }

  describe('components.html content (positive)', () => {
    const html = existsSync(repo(`${DOCS}/components.html`)) ? read('components.html') : '';
    it('is Arabic RTL and links the copied tokens.css', () => {
      expect(html).toContain('<html lang="ar" dir="rtl"');
      expect(html).toContain('assets/tokens.css');
    });
    it('has a theme toggle driving data-theme on <html>', () => {
      expect(html).toMatch(/data-theme-toggle/);
      expect(html).toMatch(/setAttribute\('data-theme'/);
    });
    it('loads fonts via @font-face from local files', () => {
      expect(html).toMatch(/@font-face/);
      expect(html).toMatch(/assets\/fonts\/ElMessiri-Bold\.ttf/);
    });
    it.each([
      'md-btn md-btn--primary', 'md-btn--secondary', 'md-btn--ghost', 'md-btn--danger', 'md-input', 'md-card',
      'md-card--inverse', 'md-row', 'md-pill md-pill--ok', 'md-pill--warn', 'md-pill--gold', 'md-pill--gold-outline',
      'md-pill--inverse', 'md-nav', 'md-dialog', 'md-empty',
    ])('uses class %s', (c) => expect(html).toContain(c));
    it.each(['الأزرار', 'الحقول', 'الكروت', 'الصفوف والحالات', 'الحوار والحالة الفاضية', 'الشعار', 'الألوان', 'الخطوط', 'التنقل السفلي'])(
      'has the Arabic section label %s',
      (label) => expect(html).toContain(label),
    );
    it('applies all 8 teacher accents via data-accent', () => {
      for (const a of ['champagne', 'sapphire', 'emerald', 'ruby', 'amethyst', 'teal', 'copper', 'graphite']) {
        expect(html).toContain(`data-accent="${a}"`);
      }
    });
    it('computes hex and contrast at runtime from getComputedStyle', () => expect(html).toContain('getComputedStyle'));
    it('references only assets that exist after sync', () => {
      const assets = docsAssets();
      for (const m of html.matchAll(/(?:src|url\()=?["']?(assets\/[^"')\s>]+)/g)) expect(assets).toHaveProperty([m[1]]);
    });
  });

  // Task 11 + preflight C2: the key screens exist and carry the content the brief names.
  describe('key screens (positive)', () => {
    const SCREENS = ['teacher-home', 'student-list', 'student-detail', 'collect-payment', 'attendance-scan', 'exam-control', 'family-home', 'teacher-page'];
    const at = (rel: string) => (existsSync(repo(`${DOCS}/screens/${rel}`)) ? read(`screens/${rel}`) : '');
    const kitBlock = (() => {
      const sheet = read('components.html');
      const start = sheet.indexOf('.md-btn {');
      const end = sheet.indexOf('</style>', start);
      return sheet.slice(start, end).trim();
    })();

    it.each([...SCREENS.map((s) => `${s}.html`), 'index.html', 'kit.css', 'screen.js'])('%s exists and has content', (f) => {
      expect(existsSync(repo(`${DOCS}/screens/${f}`)), f).toBe(true);
      expect(at(f).length, f).toBeGreaterThan(1500);
    });

    for (const s of SCREENS) {
      describe(`${s}.html`, () => {
        const html = at(`${s}.html`);
        it('is Arabic RTL and links tokens.css, the kit and the screen script', () => {
          expect(html).toContain('<html lang="ar" dir="rtl"');
          expect(html).toContain('href="../assets/tokens.css"');
          expect(html).toContain('href="kit.css"');
          expect(html).toContain('src="screen.js"');
        });
        it('has a theme toggle', () => expect(html).toMatch(/data-theme-toggle/));
        it('references only assets that exist after sync', () => {
          const assets = docsAssets();
          for (const m of html.matchAll(/["'(]\.\.\/(assets\/[^"')\s>]+)/g)) expect(assets).toHaveProperty([m[1]]);
        });
      });
    }

    it('kit.css carries the component kit of components.html verbatim', () => {
      expect(kitBlock.length).toBeGreaterThan(1000);
      expect(at('kit.css')).toContain(kitBlock);
    });
    it.each(['kit.css', 'screen.js'])('%s has no hex, no URL and logical CSS only', (f) => {
      const src = at(f);
      expect(src).not.toMatch(/#[0-9a-fA-F]{3,8}\b/);
      expect(src).not.toMatch(/https?:\/\//);
      expect(src).not.toMatch(PHYSICAL);
    });
    it('kit.css loads the bundled fonts and screen.js drives data-theme', () => {
      expect(at('kit.css')).toMatch(/@font-face/);
      expect(at('kit.css')).toContain('../assets/fonts/ElMessiri-Bold.ttf');
      expect(at('screen.js')).toMatch(/setAttribute\('data-theme'/);
    });

    const CONTENT: Record<string, string[]> = {
      'teacher-home': ['md-card md-card--inverse', 'تحصيل الشهر', 'md-progress', 'متأخرة', 'متبقي', 'مجموعات النهارده', 'md-pill--ok', 'md-pill--inverse', 'md-pill--gold-outline', 'md-nav', 'الرئيسية', 'الطلاب', 'المجموعات', 'الفواتير', 'المزيد', 'data-quick-action'],
      'student-list': ['md-input', 'type="search"', 'md-pill', 'مدفوع', 'متأخر', 'جزئي', 'md-pill--ok', 'md-pill--warn', 'md-empty'],
      'student-detail': ['role="tablist"', 'الفواتير', 'الحضور', 'الامتحانات', 'الأكواد', 'جزئي', 'data-qr', 'تدوير الكود', 'md-btn--ghost'],
      'collect-payment': ['data-amount-pad', 'md-card__value', 'تسجيل الدفع', 'md-btn--primary', 'data-outbox', 'md-dialog'],
      'attendance-scan': ['data-camera', 'scan-frame', 'data-last-scan', 'حاضر', 'غايب'],
      'exam-control': ['md-pill md-pill--ok', 'data-lan-status', 'md-card', 'data-joined', 'إنهاء الامتحان', 'md-btn--danger'],
      'family-home': ['data-child-switcher', 'data-accent="sapphire"', 'آخر امتحان', 'data-sparkline', 'الحضور', 'الواجب', 'فاتورة', 'data-notification', 'md-nav'],
      'teacher-page': ['data-teacher-logo', 'data-schedule', 'واتساب', 'فيسبوك', 'يوتيوب', 'تيك توك', 'سجّل الآن', 'صفحة على مدرّس', 'wordmark-'],
    };
    it.each(Object.entries(CONTENT))('%s shows the content the brief names', (s, needles) => {
      const html = at(`${s}.html`);
      for (const n of needles) expect(html, `${s}: ${n}`).toContain(n);
    });
    it('family-home applies the teacher accent on the teacher pill only', () => {
      const html = at('family-home.html');
      expect(html.match(/data-accent=/g)?.length).toBe(1);
      expect(html).toMatch(/<[^>]*data-accent="sapphire"[^>]*class="[^"]*teacher-pill|<[^>]*class="[^"]*teacher-pill[^"]*"[^>]*data-accent="sapphire"/);
    });
    it('teacher-page puts «سجّل الآن» in the teacher accent', () => {
      const html = at('teacher-page.html');
      expect(html).toMatch(/data-accent="[a-z]+"/);
      expect(html).toMatch(/class="[^"]*md-btn--accent[^"]*"[^>]*>[^<]*سجّل الآن/);
      expect(at('kit.css')).toMatch(/\.md-btn--accent\s*\{[^}]*var\(--md-accent\)/);
    });

    describe('index.html gallery', () => {
      const html = at('index.html');
      it('frames every screen in light and dark at 360×780', () => {
        for (const s of SCREENS) {
          expect(html, s).toContain(`src="${s}.html?theme=light`);
          expect(html, s).toContain(`src="${s}.html?theme=dark`);
        }
        expect(html).toMatch(/--phone-w:\s*360px/);
        expect(html).toMatch(/--phone-h:\s*780px/);
      });
      it('also frames teacher-page at 1280 wide', () => {
        expect(html).toMatch(/--desk-w:\s*1280px/);
        expect(html).toMatch(/class="[^"]*frame--desktop[^"]*"[^>]*>\s*<iframe[^>]*src="teacher-page\.html/);
      });
      it('links every screen and the component sheet', () => {
        for (const s of SCREENS) expect(html, s).toContain(`href="${s}.html"`);
        expect(html).toContain('href="../components.html"');
      });
    });
  });

  // Ruling P0-DIGITS + final review I1: Western digits only, the check mark is the SVG
  // icon (the glyph reads as a seven in Arabic fonts), and no «·» next to a digit.
  // logo-c-colors.html and ui-direction.html are frozen approved mockups, not linted.
  describe('Western digits, no check glyph (P0-DIGITS)', () => {
    const files = [...pages, 'screens/kit.css', 'screens/screen.js'].filter((f) => existsSync(repo(`${DOCS}/${f}`)));
    const text = (f: string) => read(f).replace(/<[^>]+>/g, ' ');
    it('lints at least the sheet and the 8 screens', () => expect(files.length).toBeGreaterThanOrEqual(11));
    it.each(files)('%s has no Arabic-Indic digits or Arabic number punctuation', (f) => {
      expect(read(f)).not.toMatch(/[\u0660-\u0669\u06F0-\u06F9\u066A-\u066C]/);
    });
    it.each(files)('%s has no check-mark glyph', (f) => expect(read(f)).not.toMatch(/[\u2713\u2714]/));
    it.each(files)('%s has no «·» separator next to a digit', (f) => {
      expect(text(f)).not.toMatch(/\d[^\S\n]*·|·[^\S\n]*\d/);
    });
    it('the ok pills in components.html carry the SVG check icon', () => {
      const html = read('components.html');
      expect(html.match(/md-pill--ok">[^<]+<svg class="icon--xs"[^>]*><path d="M5 12\.5l4\.5 4\.5L19 7\.5"\/><\/svg>/g)?.length).toBeGreaterThanOrEqual(2);
    });
  });

  describe('docs copy (final review)', () => {
    const html = existsSync(repo(`${DOCS}/components.html`)) ? read('components.html') : '';
    it('names the teal and ruby accents «بترولي» and «ياقوت أحمر»', () => {
      expect(html).toMatch(/data-accent="teal">[\s\S]*?accent-head__meta">بترولي</);
      expect(html).toMatch(/data-accent="ruby">[\s\S]*?accent-head__meta">ياقوت أحمر</);
    });
    it('contrast labels name the background in Arabic and isolate the ratio as LTR', () => {
      expect(html).not.toMatch(/' على ' \+ el\.dataset\.against/);
      expect(html).toMatch(/NAME\[el\.dataset\.against\]/);
      expect(html).toMatch(/dir = 'ltr'|setAttribute\('dir', 'ltr'\)/);
    });
    it('teacher-page eyebrow uses the high-contrast text token (>= 7:1 on bg, both themes)', async () => {
      const kit = read('screens/kit.css');
      const rule = /\.tp__honorific\s*\{([^}]*)\}/.exec(kit)?.[1] ?? '';
      expect(rule).toMatch(/color:\s*var\(--md-text\)/);
      const { contrastRatio } = await import('../../tokens/src/contrast');
      const t = JSON.parse(readFileSync(new URL('../../tokens/tokens.json', import.meta.url), 'utf8'));
      for (const mode of ['light', 'dark']) expect(contrastRatio(t.color[mode].text, t.color[mode].bg), mode).toBeGreaterThanOrEqual(7);
    });
  });

  describe('docs/brand/assets is in sync', () => {
    it('matches the generated copies byte for byte', () => {
      for (const [rel, buf] of Object.entries(docsAssets())) {
        const path = repo(`${DOCS}/${rel}`);
        expect(existsSync(path), rel).toBe(true);
        expect(readFileSync(path).equals(buf), rel).toBe(true);
      }
    });
  });
});
