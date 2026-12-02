import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { Resvg } from '@resvg/resvg-js';
import { shapeToPaths } from '../src/shape';
import { buildWordmarks, FONTS, WORDMARK, WORDMARK_COLORS } from '../src/wordmark';
import { FORBIDDEN } from './forbidden';

const dir = new URL('../assets/svg/', import.meta.url);
const read = (f: string) => readFileSync(new URL(f, dir), 'utf8');
/** Logo files have no text, so resvg need not scan the system fonts (slow on macOS). */
const NO_FONTS = { font: { loadSystemFonts: false } };
const EM_BOLD = fileURLToPath(new URL('../fonts/ElMessiri-Bold.ttf', import.meta.url));

const WORDMARK_FILES = [
  'lockup-horizontal-dark.svg',
  'lockup-horizontal-light.svg',
  'wordmark-dark.svg',
  'wordmark-light.svg',
  'wordmark-mono.svg',
  'wordmark-print.svg',
];

/** Ink bbox of one path, rendered by resvg (independent of our own bbox maths). */
function inkBBox(d: string) {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="-2000 -2000 6000 6000" width="6000" height="6000"><path d="${d}"/></svg>`;
  const b = new Resvg(svg, NO_FONTS).getBBox(); // in user units
  if (!b) throw new Error('empty path');
  return { x: b.x, y: b.y, w: b.width, h: b.height };
}

/** Ink bbox of a whole SVG file, in its user units. */
function fileBBox(svg: string) {
  const vb = svg.match(/viewBox="([^"]+)"/)![1]!.split(' ').map(Number);
  const b = new Resvg(svg, NO_FONTS).getBBox()!; // in user (viewBox) units
  return { vb, x: b.x, y: b.y, w: b.width, h: b.height };
}

const pathsWithFill = (svg: string, fill: string) =>
  [...svg.matchAll(/<path d="([^"]+)" fill="([^"]+)"/g)].filter((m) => m[2] === fill).map((m) => m[1]!);

describe('shapeToPaths (HarfBuzz)', () => {
  const word = shapeToPaths(EM_BOLD, 'مدرس', 1000);

  it('shapes مدرس into 4 glyphs with no missing glyphs', () => {
    expect(word.glyphs).toHaveLength(4);
    expect(word.missing).toBe(0);
    expect(word.advance).toBeGreaterThan(0);
  });

  it('applies contextual forms: م and د differ from their isolated glyphs', () => {
    const byCluster = (c: number) => word.glyphs.find((g) => g.cluster === c)!;
    expect(byCluster(0).id).not.toBe(shapeToPaths(EM_BOLD, 'م', 1000).glyphs[0]!.id);
    expect(byCluster(1).id).not.toBe(shapeToPaths(EM_BOLD, 'د', 1000).glyphs[0]!.id);
  });

  it('returns glyphs in visual RTL order: x increases as the cluster decreases', () => {
    expect(word.glyphs.map((g) => g.cluster)).toEqual([3, 2, 1, 0]);
    for (let i = 1; i < word.glyphs.length; i++) expect(word.glyphs[i]!.x).toBeGreaterThan(word.glyphs[i - 1]!.x);
  });

  it('flips Y into SVG space (letters sit above the baseline at y < 0) and places each glyph at its x', () => {
    for (const g of word.glyphs) {
      const b = inkBBox(g.d);
      expect(b.y, `glyph ${g.id}`).toBeLessThan(0);
      expect(b.x, `glyph ${g.id}`).toBeGreaterThan(g.x - 100);
      expect(b.x + b.w, `glyph ${g.id}`).toBeLessThan(word.advance + 100);
    }
  });

  it('scales linearly with sizeUnits and rounds to 2 decimals', () => {
    const half = shapeToPaths(EM_BOLD, 'مدرس', 500);
    expect(half.advance).toBeCloseTo(word.advance / 2, 1);
    for (const g of word.glyphs) {
      expect(g.d).toMatch(/^M/);
      for (const n of g.d.match(/-?\d+(\.\d+)?/g)!) expect(n.split('.')[1]?.length ?? 0).toBeLessThanOrEqual(2);
    }
  });

  it('counts missing glyphs (C9)', () => {
    expect(shapeToPaths(EM_BOLD, '\u{1F600}', 1000).missing).toBe(1);
  });

  it('is deterministic', () => {
    expect(shapeToPaths(EM_BOLD, 'مدرس', 1000)).toEqual(word);
  });
});

describe('wordmark SVG set', () => {
  const built = buildWordmarks();

  it('builds exactly the wordmark and lockup files', () => {
    expect(Object.keys(built).sort()).toEqual(WORDMARK_FILES);
  });

  it('every committed file is byte-identical to buildWordmarks()', () => {
    for (const f of WORDMARK_FILES) expect(read(f), f).toBe(built[f]);
  });

  it('every file passes the forbidden-pattern check and renders', () => {
    for (const f of WORDMARK_FILES) {
      expect(read(f), f).not.toMatch(FORBIDDEN);
      expect(read(f), f).toContain('<!-- v0: engineering master, designer may refine -->');
      expect(new Resvg(read(f), { ...NO_FONTS, fitTo: { mode: 'width', value: 120 } }).render().width, f).toBe(120);
    }
  });

  it('the shadda sits centred over the ر, 6% of the font size above its top', () => {
    const size = WORDMARK.size;
    const r = shapeToPaths(FONTS.elMessiriBold(), 'مدرس', size).glyphs.find((g) => g.cluster === 2)!;
    const rb = inkBBox(r.d);
    const [shadda] = pathsWithFill(built['wordmark-light.svg']!, WORDMARK_COLORS.light.shadda);
    expect(shadda).toBeDefined();
    const sb = inkBBox(shadda!);
    expect(Math.abs(sb.x + sb.w / 2 - (rb.x + rb.w / 2))).toBeLessThanOrEqual(0.02 * rb.w);
    expect(rb.y - (sb.y + sb.h)).toBeCloseTo(0.06 * size, 0);
    // Shadda size: its 60-unit design box spans WORDMARK.shaddaBox of the font size.
    expect(sb.w).toBeGreaterThan(0.4 * size);
    expect(sb.w).toBeLessThan(0.5 * size);
  });

  it('the viewBox is the ink bbox plus 8% padding', () => {
    for (const f of WORDMARK_FILES) {
      const b = fileBBox(read(f));
      const [vx, vy, vw, vh] = b.vb as [number, number, number, number];
      expect(vw / b.w, f).toBeCloseTo(1.16, 1);
      expect(vh / b.h, f).toBeCloseTo(1.16, 1);
      expect(Math.abs(b.x - vx - 0.08 * b.w), f).toBeLessThan(0.01 * b.w + 1);
      expect(Math.abs(b.y - vy - 0.08 * b.h), f).toBeLessThan(0.01 * b.h + 1);
    }
  });

  it('dark: ivory letters, champagne-gradient shadda, #D9B46A tagline; transparent background', () => {
    const svg = built['wordmark-dark.svg']!;
    expect(pathsWithFill(svg, '#F3E9D2')).toHaveLength(1);
    expect(pathsWithFill(svg, 'url(#mdr-champ)')).toHaveLength(1);
    expect(pathsWithFill(svg, '#D9B46A')).toHaveLength(1);
    expect(svg).toContain('<stop offset="0.45" stop-color="#D9B46A"/>');
    expect(svg).not.toMatch(/<rect/);
  });

  it('light: onyx letters, solid #A67C34 shadda, #8A6A2C tagline; no gradient', () => {
    const svg = built['wordmark-light.svg']!;
    expect(pathsWithFill(svg, '#0A0A0B')).toHaveLength(1);
    expect(pathsWithFill(svg, '#A67C34')).toHaveLength(1);
    expect(pathsWithFill(svg, '#8A6A2C')).toHaveLength(1);
    expect(svg).not.toMatch(/Gradient/);
  });

  it('mono: every fill is #0A0A0B', () => {
    const svg = built['wordmark-mono.svg']!;
    expect(new Set([...svg.matchAll(/#[0-9A-Fa-f]{3,8}\b/g)].map((m) => m[0]))).toEqual(new Set(['#0A0A0B']));
    expect(svg).not.toMatch(/Gradient|opacity/);
  });

  it('print: two spot colours only (#0A0A0B letters, #A67C34 shadda), no gradient, no transparency', () => {
    const svg = built['wordmark-print.svg']!;
    expect(svg).not.toMatch(/linearGradient|opacity|fill-opacity/);
    expect(new Set([...svg.matchAll(/#[0-9A-Fa-f]{3,8}\b/g)].map((m) => m[0]))).toEqual(new Set(['#0A0A0B', '#A67C34']));
    expect(pathsWithFill(svg, '#0A0A0B').length).toBeGreaterThan(0);
    expect(pathsWithFill(svg, '#A67C34').length).toBeGreaterThan(0);
    expect(svg).not.toMatch(/url\(/);
  });

  it('wordmark colours equal tokens.json', () => {
    const t = JSON.parse(readFileSync(new URL('../../tokens/tokens.json', import.meta.url), 'utf8'));
    expect(WORDMARK_COLORS.dark.letters).toBe(t.color.dark.text);
    expect(WORDMARK_COLORS.dark.tagline).toBe(t.brand.champagne);
    expect(WORDMARK_COLORS.light.letters).toBe(t.brand.onyx);
    expect(WORDMARK_COLORS.light.shadda).toBe(t.brand.champagneDeep);
    expect(WORDMARK_COLORS.light.tagline).toBe(t.color.light.goldText);
  });

  it('lockups: icon on the right of the wordmark (RTL), both vertically centred', () => {
    for (const mode of ['light', 'dark'] as const) {
      const svg = built[`lockup-horizontal-${mode}.svg`]!;
      const g = svg.match(/<g transform="translate\(([-\d.]+) ([-\d.]+)\) scale\(([\d.]+)\)">/);
      expect(g, mode).not.toBeNull();
      const [tx, ty, k] = [Number(g![1]), Number(g![2]), Number(g![3])];
      const letters = pathsWithFill(svg, WORDMARK_COLORS[mode].letters);
      expect(letters, mode).toHaveLength(1);
      const lb = inkBBox(letters[0]!);
      expect(tx, mode).toBeGreaterThan(lb.x + lb.w);
      const word = built[`wordmark-${mode}.svg`]!;
      for (const [d] of [...word.matchAll(/<path d="([^"]+)"/g)].map((m) => [m[1]!])) expect(svg).toContain(d);
      const iconMid = ty + 50 * k;
      const fb = fileBBox(svg);
      expect(Math.abs(iconMid - (fb.y + fb.h / 2)), mode).toBeLessThan(1);
      expect(svg).toContain('fill="url(#mdr-onyx)"');
    }
  });

  it('bundled fonts are byte-identical to packages/mudarris_design/fonts', () => {
    for (const f of ['ElMessiri-Bold.ttf', 'IBMPlexSansArabic-Light.ttf', 'ElMessiri-OFL.txt', 'IBMPlexSansArabic-OFL.txt']) {
      const a = readFileSync(new URL(`../fonts/${f}`, import.meta.url));
      const b = readFileSync(new URL(`../../mudarris_design/fonts/${f}`, import.meta.url));
      expect(a.equals(b), f).toBe(true);
    }
  });

  it('buildWordmarks is deterministic', () => {
    expect(buildWordmarks()).toEqual(built);
  });
});
