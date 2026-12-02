import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { Resvg } from '@resvg/resvg-js';
import { buildIcons, ICON_COLORS } from '../src/svg';
import { pathBBox } from '../src/outline';
import { SAFE_ZONE } from '../src/geometry';
import { FORBIDDEN } from './forbidden';

const dir = new URL('../assets/svg/', import.meta.url);
const read = (f: string) => readFileSync(new URL(f, dir), 'utf8');

const EXPECTED = [
  'adaptive-background.svg',
  'adaptive-foreground.svg',
  'adaptive-monochrome.svg',
  'favicon.svg',
  'icon-mono-dark.svg',
  'icon-mono-light.svg',
  'icon.svg',
  'shadda-gold.svg',
];

const files = (): string[] =>
  existsSync(dir) ? readdirSync(dir).filter((f) => f.endsWith('.svg')).sort() : [];

/** The `d` of every <path> in an SVG. */
const paths = (svg: string): string[] => [...svg.matchAll(/<path[^>]* d="([^"]+)"/g)].map((m) => m[1]!);

/** Bounding box of an M/L/Z path, computed from its points. */
function pointsBBox(d: string) {
  const n = d.replace(/[MLZ]/g, ' ').trim().split(/[\s,]+/).map(Number);
  const xs = n.filter((_, i) => i % 2 === 0);
  const ys = n.filter((_, i) => i % 2 === 1);
  const x0 = Math.min(...xs);
  const y0 = Math.min(...ys);
  return { x0, y0, x1: Math.max(...xs), y1: Math.max(...ys) };
}

describe('icon SVG set', () => {
  it('assets/svg holds exactly the expected icon files (wordmark-*/lockup-* are covered by wordmark.test)', () => {
    expect(files().filter((f) => !/^(wordmark|lockup)-/.test(f))).toEqual(EXPECTED);
  });

  it('every committed file is byte-identical to buildIcons()', () => {
    const built = buildIcons();
    expect(Object.keys(built).sort()).toEqual(EXPECTED);
    for (const f of EXPECTED) expect(read(f), f).toBe(built[f]);
  });

  it('no file contains text, styles, images, filters, fonts, strokes or external refs', () => {
    expect(files().length).toBeGreaterThan(0);
    for (const f of files()) expect(read(f), f).not.toMatch(FORBIDDEN);
  });

  it('every file opens with the svg tag, the designer note and an accessible name', () => {
    for (const f of files()) {
      const svg = read(f);
      expect(svg.startsWith('<svg xmlns="http://www.w3.org/2000/svg" viewBox="'), f).toBe(true);
      expect(svg, f).toContain('<!-- v0: engineering master, designer may refine -->');
      expect(svg, f).toMatch(/^<svg [^>]*role="img"[^>]*aria-label="مدرّس"/);
      for (const id of svg.matchAll(/ id="([^"]+)"/g)) expect(id[1], f).toMatch(/^mdr-/);
      for (const ref of svg.matchAll(/url\(#([^)]+)\)/g)) {
        expect(svg, f).toContain(`<defs>`);
        expect(svg, f).toContain(` id="${ref[1]}"`);
      }
    }
  });

  it('every file renders with resvg (parse check)', () => {
    for (const f of files()) {
      const png = new Resvg(read(f), { fitTo: { mode: 'width', value: 64 }, font: { loadSystemFonts: false } }).render();
      expect(png.width, f).toBe(64);
    }
  });

  it('icon.svg gradient stops are the champagne stops', () => {
    const svg = read('icon.svg');
    const champ = svg.match(/<linearGradient id="mdr-champ"[^>]*>(.*?)<\/linearGradient>/)?.[1];
    expect(champ).toBeDefined();
    const stops = [...champ!.matchAll(/<stop offset="([^"]+)" stop-color="([^"]+)"\/>/g)].map(
      (m) => `${m[2]}@${m[1]}`,
    );
    expect(stops).toEqual(['#F6E7C1@0', '#D9B46A@0.45', '#A67C34@1']);
  });

  it('icon.svg: onyx radial tile, evenodd champagne hairline ring, champagne shadda; no stroke', () => {
    const svg = read('icon.svg');
    expect(svg).toContain('viewBox="0 0 100 100"');
    expect(svg).toMatch(/<radialGradient id="mdr-onyx" cx="0.3" cy="0.2" r="1">/);
    expect(svg).toMatch(/<path d="[^"]+" fill="url\(#mdr-onyx\)"\/>/);
    expect(svg).toMatch(/<path d="[^"]+" fill="url\(#mdr-champ\)" fill-opacity="0.35" fill-rule="evenodd"\/>/);
    expect(paths(svg)).toHaveLength(3);
  });

  it('adaptive-foreground: shadda width 54, centred at (54,54), inside the safe zone', () => {
    const svg = read('adaptive-foreground.svg');
    expect(svg).toContain('viewBox="0 0 108 108"');
    const [d] = paths(svg);
    const b = pointsBBox(d!);
    const lo = (108 * (1 - SAFE_ZONE)) / 2; // 21
    const hi = 108 - lo; // 87
    expect(b.x0).toBeGreaterThanOrEqual(lo);
    expect(b.y0).toBeGreaterThanOrEqual(lo);
    expect(b.x1).toBeLessThanOrEqual(hi);
    expect(b.y1).toBeLessThanOrEqual(hi);
    expect(b.x1 - b.x0).toBeCloseTo(54, 1);
    expect((b.x0 + b.x1) / 2).toBeCloseTo(54, 1);
    expect((b.y0 + b.y1) / 2).toBeCloseTo(54, 1);
    // pathBBox agrees with the point scan for a polyline.
    const pb = pathBBox(d!);
    expect(pb.w).toBeCloseTo(b.x1 - b.x0, 2);
  });

  it('adaptive-monochrome is the foreground geometry in black; background is full-bleed onyx', () => {
    const fg = read('adaptive-foreground.svg');
    const mono = read('adaptive-monochrome.svg');
    expect(paths(mono)).toEqual(paths(fg));
    expect(mono).toContain('fill="#000000"');
    const bg = read('adaptive-background.svg');
    expect(bg).toContain('viewBox="0 0 108 108"');
    expect(bg).toMatch(/<rect x="0" y="0" width="108" height="108" fill="url\(#mdr-onyx\)"\/>/);
  });

  it('favicon: 32 box, onyx r=7 square, solid #D9B46A shadda at 70% width, no hairline', () => {
    const svg = read('favicon.svg');
    expect(svg).toContain('viewBox="0 0 32 32"');
    expect(svg).toContain('<rect x="0" y="0" width="32" height="32" rx="7" fill="#0A0A0B"/>');
    expect(svg).not.toContain('<defs>');
    expect(svg).not.toContain('@media');
    const ds = paths(svg);
    expect(ds).toHaveLength(1);
    expect(svg).toContain('fill="#D9B46A"');
    const b = pointsBBox(ds[0]!);
    expect(b.x1 - b.x0).toBeCloseTo(32 * 0.7, 1);
    expect((b.x0 + b.x1) / 2).toBeCloseTo(16, 1);
    expect((b.y0 + b.y1) / 2).toBeCloseTo(16, 1);
  });

  it('mono variants are the shadda plus the squircle ring in one colour, on transparent', () => {
    for (const [f, hex] of [
      ['icon-mono-dark.svg', '#0A0A0B'],
      ['icon-mono-light.svg', '#FAF7F0'],
    ] as const) {
      const svg = read(f);
      expect(svg, f).toContain('viewBox="0 0 100 100"');
      expect(svg, f).not.toContain('<defs>');
      expect(paths(svg), f).toHaveLength(2);
      const fills = [...svg.matchAll(/fill="([^"]+)"/g)].map((m) => m[1]);
      expect(new Set(fills), f).toEqual(new Set([hex]));
      expect(paths(svg)[1], f).toBe(paths(read('icon.svg'))[2]);
    }
  });

  it('shadda-gold.svg holds the single icon-space shadda outline with the champagne fill', () => {
    const svg = read('shadda-gold.svg');
    const ds = paths(svg);
    expect(ds).toHaveLength(1);
    expect(ds[0]).toBe(paths(read('icon.svg'))[2]);
    expect(svg).toMatch(/<path d="[^"]+" fill="url\(#mdr-champ\)"\/>/);
  });

  it('buildIcons is deterministic', () => {
    expect(buildIcons()).toEqual(buildIcons());
  });

  it('icon colours equal tokens.json (brand palette and gradients)', () => {
    const t = JSON.parse(readFileSync(new URL('../../tokens/tokens.json', import.meta.url), 'utf8'));
    expect(ICON_COLORS.onyx).toBe(t.brand.onyx);
    expect(ICON_COLORS.ivory).toBe(t.brand.ivory);
    expect(ICON_COLORS.champagne).toBe(t.brand.champagne);
    expect(ICON_COLORS.champagneStops).toEqual(t.gradient.champagne.stops);
    expect(ICON_COLORS.onyxRadial).toEqual(t.gradient.onyxRadial);
  });

  it('icon.svg renders like the approved mockup (option C, palette 1)', () => {
    // The stroked original from docs/brand/logo-c-colors.html.
    const mock =
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><defs>' +
      '<linearGradient id="champ" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#F6E7C1"/><stop offset=".45" stop-color="#D9B46A"/><stop offset="1" stop-color="#A67C34"/></linearGradient>' +
      '<radialGradient id="bgOnyx" cx=".3" cy=".2" r="1"><stop offset="0" stop-color="#26262A"/><stop offset="1" stop-color="#0A0A0B"/></radialGradient></defs>' +
      '<rect x="2" y="2" width="96" height="96" rx="24" fill="url(#bgOnyx)"/>' +
      '<rect x="2.5" y="2.5" width="95" height="95" rx="23.5" fill="none" stroke="url(#champ)" stroke-opacity=".35"/>' +
      '<path d="M27 58 C33 43,40 43,42 56 C44 43,52 43,54 56 C56 43,64 41,73 49" fill="none" stroke="url(#champ)" stroke-width="7" stroke-linecap="round" stroke-linejoin="round"/></svg>';
    const px = (svg: string) => new Resvg(svg, { fitTo: { mode: 'width', value: 200 }, font: { loadSystemFonts: false } }).render().pixels;
    const a = px(read('icon.svg'));
    const b = px(mock);
    expect(a.length).toBe(b.length);
    let sum = 0;
    let big = 0;
    for (let i = 0; i < a.length; i++) {
      const d = Math.abs(a[i]! - b[i]!);
      sum += d;
      if (d > 64) big++;
    }
    // Mean channel difference under 1/255; only edge pixels may differ noticeably.
    expect(sum / a.length).toBeLessThan(1);
    expect(big / a.length).toBeLessThan(0.002);
  });
});

