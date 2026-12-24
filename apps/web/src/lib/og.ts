// The teacher OG share image (1200x630 PNG): HarfBuzz-shaped Arabic outlines (@mudarris/brand/shape) rendered by resvg.
// SERVER ONLY: @mudarris/brand/shape loads WASM with a top-level await and reads fonts with node:fs.
// Every piece of teacher text is shaped to <path> outlines, so no teacher-controlled string is ever written into the SVG.
import 'server-only';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { shapeToPaths, translatePath, type Shaped } from '@mudarris/brand/shape';
import { Resvg } from '@resvg/resvg-js';
import { tokens } from '@mudarris/tokens';
import { LOGO_SVGS } from '@/components/ui/logo-svgs.generated';
import { gradeLabel } from './labels';
import { teacherNoun } from './page-model';
import { teacherName, type PublicPage } from './public-page';

export const OG_W = 1200;
export const OG_H = 630;

// The page's own top, for a picture that is seen small: a solid band of his colour, his initial, his name as large as it fits.
const RIGHT = 1116;
const TILE = { size: 128, y: 60, radius: 36 };
const ROLE = { size: 40, min: 26, maxWidth: 860, baseline: 248 };
const NAME = { size: 116, min: 52, maxWidth: 1032, baseline: 372 };
const CHIP = { size: 34, y: 424, height: 62, pad: 26, gap: 14, radius: 16, maxWidth: 1032 };

/** A glyph the brand fonts lack (e.g. emoji): the caller serves the default OG image instead. */
export class OgGlyphError extends Error {}

/**
 * Brand fonts, from the one folder next/font/local also reads (preflight C11). `process.cwd()` is apps/web in dev and
 * tests, and `.next/standalone/apps/web` in the standalone server (server.js chdirs there), where
 * outputFileTracingIncludes copies the fonts to the same relative path. MUDARRIS_FONTS_DIR overrides it.
 */
function fontsDir(): string {
  return process.env.MUDARRIS_FONTS_DIR || path.join(/* turbopackIgnore: true */ process.cwd(), '../../packages/mudarris_design/fonts');
}

const fontCache = new Map<string, Uint8Array>();
/** Font bytes, read once per process (the shaper caches the HarfBuzz face per byte array). */
function font(file: string): Uint8Array {
  let b = fontCache.get(file);
  if (!b) fontCache.set(file, (b = new Uint8Array(readFileSync(path.join(fontsDir(), file)))));
  return b;
}

/** Shape `text` at `size`, shrinking (down to `min`) until it fits `maxWidth`. */
function fit(fontBytes: Uint8Array, text: string, size: number, min: number, maxWidth: number): { shaped: Shaped; size: number } {
  let shaped = shapeToPaths(fontBytes, text, size);
  if (shaped.advance > maxWidth) {
    const s = Math.max(min, Math.floor((size * maxWidth) / shaped.advance));
    shaped = shapeToPaths(fontBytes, text, s);
    return { shaped, size: s };
  }
  return { shaped, size };
}

/** One <path> for a shaped run whose right edge sits at `right`; squeezed horizontally only if still too wide at `min`. */
function runPath(shaped: Shaped, right: number, baseline: number, maxWidth: number, fill: string): string {
  const width = Math.min(shaped.advance, maxWidth);
  const left = right - width;
  const d = shaped.glyphs.map((g) => g.d).filter(Boolean).join(' ');
  if (!d) return '';
  if (shaped.advance <= maxWidth) return `<path fill="${fill}" d="${translatePath(d, left, baseline)}"/>`;
  const k = Math.round((maxWidth / shaped.advance) * 10000) / 10000;
  return `<path fill="${fill}" transform="translate(${left} ${baseline}) scale(${k} 1)" d="${d}"/>`;
}

const LOCKUP_H = 50;
/** The lockup for dark grounds, at the bottom-left. */
function lockup(): string {
  const art = LOGO_SVGS.lockup.dark;
  const vb = /viewBox="([-\d.\s]+)"/.exec(art)?.[1];
  if (!vb) return '';
  const [, , w, h] = vb.trim().split(/\s+/).map(Number) as [number, number, number, number];
  const width = Math.round((LOCKUP_H * w) / h);
  const inner = art.replace(/^<svg[^>]*>/, '').replace(/<\/svg>\s*$/, '');
  return `<svg x="84" y="${OG_H - 58 - LOCKUP_H}" width="${width}" height="${LOCKUP_H}" viewBox="${vb}">${inner}</svg>`;
}

/** His initial on a white tile, as on the page without a logo. (A logo is WebP, which this renderer does not read.) */
function tile(letter: string, accent: string): string {
  const x = RIGHT - TILE.size;
  const box = `<rect x="${x}" y="${TILE.y}" width="${TILE.size}" height="${TILE.size}" rx="${TILE.radius}" fill="${tokens.brand.paper}"/>`;
  const shaped = shapeToPaths(font('Zain-ExtraBold.ttf'), letter, 78);
  if (shaped.missing > 0) return '';
  return box + runPath(shaped, x + TILE.size / 2 + shaped.advance / 2, TILE.y + 88, TILE.size, accent);
}

/** The grades he teaches, as many as fit on one line. */
function chips(grades: string[], ink: string): string {
  let right = RIGHT;
  const out: string[] = [];
  for (const g of grades) {
    const shaped = shapeToPaths(font('Zain-Bold.ttf'), g, CHIP.size);
    const width = Math.round(shaped.advance + CHIP.pad * 2);
    if (shaped.missing > 0 || right - width < RIGHT - CHIP.maxWidth) break;
    out.push(
      `<rect x="${right - width}" y="${CHIP.y}" width="${width}" height="${CHIP.height}" rx="${CHIP.radius}" fill="${ink}" fill-opacity="0.18"/>`,
      runPath(shaped, right - CHIP.pad, CHIP.y + 43, shaped.advance, ink),
    );
    right -= width + CHIP.gap;
  }
  return out.join('');
}

/** The shaper does no bidi (Phase 0 C9): Latin letters or digits in an Arabic run would draw reversed. */
const NEEDS_BIDI = /[\p{Script=Latin}\p{Nd}]/u;

const NAME_MAX_GRAPHEMES = 60;
const SUBJECTS_MAX = 3;
const SUBJECTS_MAX_CHARS = 60;
const GRADES_MAX = 6;
const ELLIPSIS = '…';

/**
 * Caps teacher text before shaping (P5-OG): the name at 60 graphemes and the subjects at the first 3, joined text at
 * 60 chars, each with «…». Shaping cost stays bounded whatever the API sends.
 */
export function capOgText({ name, subjects }: { name: string; subjects: string[] }): { name: string; subjects: string } {
  // Pre-slice so the segmenter never walks a huge string (a grapheme is far below 16 code units).
  const graphemes = Array.from(new Intl.Segmenter('ar', { granularity: 'grapheme' }).segment(name.slice(0, NAME_MAX_GRAPHEMES * 16 + 16)), (g) => g.segment);
  const cappedName = graphemes.length > NAME_MAX_GRAPHEMES || name.length > NAME_MAX_GRAPHEMES * 16 + 16 ? graphemes.slice(0, NAME_MAX_GRAPHEMES).join('') + ELLIPSIS : name;
  const joined = subjects.slice(0, SUBJECTS_MAX).map((x) => x.slice(0, SUBJECTS_MAX_CHARS + 1)).join('، ');
  const cappedSubjects = joined.length > SUBJECTS_MAX_CHARS ? joined.slice(0, SUBJECTS_MAX_CHARS) + ELLIPSIS : joined;
  return { name: cappedName, subjects: cappedSubjects };
}

export async function buildTeacherOgSvg(page: PublicPage): Promise<string> {
  const text = capOgText({ name: teacherName(page), subjects: page.subjects });
  if (NEEDS_BIDI.test(text.name) || NEEDS_BIDI.test(text.subjects)) throw new OgGlyphError('mixed-direction text needs bidi');
  const name = fit(font('Zain-ExtraBold.ttf'), text.name, NAME.size, NAME.min, NAME.maxWidth);
  if (name.shaped.missing > 0) throw new OgGlyphError('name has glyphs the brand font lacks');

  const { color: accent, on } = tokens.teacherAccents[page.accent] ?? tokens.teacherAccents.green;
  let role = '';
  if (text.subjects) {
    const sub = fit(font('Zain-Bold.ttf'), `${teacherNoun(page.gender)} ${text.subjects}`, ROLE.size, ROLE.min, ROLE.maxWidth);
    if (sub.shaped.missing === 0) role = runPath(sub.shaped, RIGHT, ROLE.baseline, ROLE.maxWidth, on);
  }
  const grades = page.gradesTaught.slice(0, GRADES_MAX).map(gradeLabel).filter((g): g is string => g !== null);

  return [
    `<svg xmlns="http://www.w3.org/2000/svg" width="${OG_W}" height="${OG_H}" viewBox="0 0 ${OG_W} ${OG_H}">`,
    `<rect width="${OG_W}" height="${OG_H}" fill="${accent}"/>`,
    tile(Array.from(page.displayName.trim())[0] ?? '', accent),
    role,
    `<g data-name-size="${name.size}" data-name-width="${Math.min(name.shaped.advance, NAME.maxWidth)}">`,
    runPath(name.shaped, RIGHT, NAME.baseline, NAME.maxWidth, on),
    `</g>`,
    chips(grades, on),
    lockup(),
    `</svg>`,
  ].join('');
}

/** The PNG bytes. Deterministic for the same page (no system fonts, no clock). */
export async function renderTeacherOg(page: PublicPage): Promise<Buffer> {
  const svg = await buildTeacherOgSvg(page);
  return new Resvg(svg, { font: { loadSystemFonts: false }, fitTo: { mode: 'original' } }).render().asPng();
}

/**
 * In-process LRU of rendered PNGs keyed by slug + updatedAt (P5-OG): the CDN-less VPS would otherwise shape and
 * rasterise on every request. `?v=` is ignored; updatedAt changes whenever the page data does. Failures are not cached.
 */
export function createOgCache(render: (page: PublicPage) => Promise<Buffer>, max = 300) {
  const lru = new Map<string, Buffer>();
  return {
    async get(page: PublicPage): Promise<Buffer> {
      const key = `${page.slug}\n${page.updatedAt}`;
      const hit = lru.get(key);
      if (hit) {
        lru.delete(key);
        lru.set(key, hit);
        return hit;
      }
      const png = await render(page);
      lru.set(key, png);
      while (lru.size > max) lru.delete(lru.keys().next().value as string);
      return png;
    },
    size: () => lru.size,
  };
}

export const ogCache = createOgCache(renderTeacherOg, 300);
