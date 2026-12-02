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
