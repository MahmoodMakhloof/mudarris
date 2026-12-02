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
import { teacherName, type PublicPage } from './public-page';

export const OG_W = 1200;
export const OG_H = 630;

const NAME = { size: 72, min: 44, maxWidth: 960, right: 1104, baseline: 300 };
const SUB = { size: 34, min: 24, maxWidth: 960, right: 1104, baseline: 372 };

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

const LOCKUP_H = 52;
/** The dark lockup (light artwork for the onyx ground), nested at the bottom-left. */
function lockup(): string {
  const art = LOGO_SVGS.lockup.dark;
  const vb = /viewBox="([-\d.\s]+)"/.exec(art)?.[1];
  if (!vb) return '';
  const [, , w, h] = vb.trim().split(/\s+/).map(Number) as [number, number, number, number];
  const width = Math.round((LOCKUP_H * w) / h);
  const inner = art.replace(/^<svg[^>]*>/, '').replace(/<\/svg>\s*$/, '');
  return `<svg x="96" y="${OG_H - 72 - LOCKUP_H}" width="${width}" height="${LOCKUP_H}" viewBox="${vb}">${inner}</svg>`;
}

export async function buildTeacherOgSvg(page: PublicPage): Promise<string> {
  const name = fit(font('ElMessiri-Bold.ttf'), teacherName(page), NAME.size, NAME.min, NAME.maxWidth);
  if (name.shaped.missing > 0) throw new OgGlyphError('name has glyphs the brand font lacks');

  const subjectsText = page.subjects.join(' · ');
  let subjects = '';
  if (subjectsText) {
    const sub = fit(font('IBMPlexSansArabic-SemiBold.ttf'), subjectsText, SUB.size, SUB.min, SUB.maxWidth);
    if (sub.shaped.missing === 0) subjects = runPath(sub.shaped, SUB.right, SUB.baseline, SUB.maxWidth, tokens.brand.champagne);
  }

  const bg = tokens.gradient.onyxRadial;
  const stops = bg.stops.map(([c, o]) => `<stop offset="${o}" stop-color="${c}"/>`).join('');
  const frame = tokens.brand.champagne;
  return [
    `<svg xmlns="http://www.w3.org/2000/svg" width="${OG_W}" height="${OG_H}" viewBox="0 0 ${OG_W} ${OG_H}">`,
    `<defs><radialGradient id="og-bg" cx="${bg.cx}" cy="${bg.cy}" r="${bg.r}">${stops}</radialGradient></defs>`,
    `<rect width="${OG_W}" height="${OG_H}" fill="url(#og-bg)"/>`,
    `<rect x="24" y="24" width="${OG_W - 48}" height="${OG_H - 48}" rx="20" fill="none" stroke="${frame}" stroke-opacity="0.55" stroke-width="1.5"/>`,
    `<g data-name-size="${name.size}" data-name-width="${Math.min(name.shaped.advance, NAME.maxWidth)}">`,
    runPath(name.shaped, NAME.right, NAME.baseline, NAME.maxWidth, tokens.color.dark.text),
    `</g>`,
    subjects,
    lockup(),
    `</svg>`,
  ].join('');
}

/** The PNG bytes. Deterministic for the same page (no system fonts, no clock). */
export async function renderTeacherOg(page: PublicPage): Promise<Buffer> {
  const svg = await buildTeacherOgSvg(page);
  return new Resvg(svg, { font: { loadSystemFonts: false }, fitTo: { mode: 'original' } }).render().asPng();
}
