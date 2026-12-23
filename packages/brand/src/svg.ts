// Builds every logo SVG from the geometry in ./geometry.ts. Solid filled shapes only (no gradient, stroke, text or
// external reference), so the files look the same in browsers, resvg, Android and design tools.

import { MARK_D, SAFE_ZONE, TILE, WORD_BOX, WORD_D, WORD_SHADDA_D } from './geometry';
import { ADAPTIVE_CANVAS, ADAPTIVE_MARK_WIDTH, BRAND, FAVICON, LAUNCHER_BACKGROUND, LOCKUP, WORDMARK_COLORS, WORDMARK_PADDING, type WordmarkColors } from './palette';
import { fitPath, fmt, svgDoc } from './svgdoc';

export * from './palette';
export * from './svgdoc';
if (ADAPTIVE_MARK_WIDTH > ADAPTIVE_CANVAS * SAFE_ZONE) throw new Error('svg: adaptive mark wider than the safe zone');

const tile = (fill: string) => `<rect x="${TILE.x}" y="${TILE.y}" width="${TILE.w}" height="${TILE.h}" rx="${TILE.r}" fill="${fill}"/>`;
const mark = (fill: string, d = MARK_D) => `<path d="${d}" fill="${fill}"/>`;
const letters = (c: WordmarkColors): string[] => [`<path d="${WORD_D}" fill="${c.letters}"/>`, `<path d="${WORD_SHADDA_D}" fill="${c.shadda}"/>`];

function wordmark(c: WordmarkColors): string {
  const p = WORDMARK_PADDING;
  return svgDoc([-p, -p, WORD_BOX.w + 2 * p, WORD_BOX.h + 2 * p].map(fmt).join(' '), letters(c));
}

/** The tile on the right of the word (RTL order), centred on the word's height. */
function lockup(c: WordmarkColors, tileFill: string, markFill: string): string {
  const size = LOCKUP.tile * WORD_BOX.h;
  const x = WORD_BOX.w + LOCKUP.gap * WORD_BOX.h;
  const y = (WORD_BOX.h - size) / 2;
  const p = WORDMARK_PADDING;
  return svgDoc([-p, y - p, x + size + 2 * p, size + 2 * p].map(fmt).join(' '), [
    ...letters(c),
    `<g transform="translate(${fmt(x)} ${fmt(y)}) scale(${size / 100})">`,
    tile(tileFill),
    mark(markFill),
    '</g>',
  ]);
}

/** Every SVG, filename -> file text. Deterministic. */
export function buildSvgs(): Record<string, string> {
  const half = ADAPTIVE_CANVAS / 2;
  const av = `0 0 ${ADAPTIVE_CANVAS} ${ADAPTIVE_CANVAS}`;
  const adaptive = fitPath(MARK_D, ADAPTIVE_MARK_WIDTH, half, half);
  const { size, r, markWidth } = FAVICON;
  const C = WORDMARK_COLORS;
  return {
    'adaptive-background.svg': svgDoc(av, [`<rect x="0" y="0" width="${ADAPTIVE_CANVAS}" height="${ADAPTIVE_CANVAS}" fill="${LAUNCHER_BACKGROUND}"/>`]),
    'adaptive-foreground.svg': svgDoc(av, [mark(BRAND.paper, adaptive)]),
    'adaptive-monochrome.svg': svgDoc(av, [mark('#000000', adaptive)]),
    'favicon.svg': svgDoc(`0 0 ${size} ${size}`, [
      `<rect x="0" y="0" width="${size}" height="${size}" rx="${r}" fill="${BRAND.green}"/>`,
      mark(BRAND.paper, fitPath(MARK_D, markWidth, size / 2, size / 2)),
    ]),
    'icon.svg': svgDoc('0 0 100 100', [tile(BRAND.green), mark(BRAND.paper)]),
    'icon-white.svg': svgDoc('0 0 100 100', [tile(BRAND.paper), mark(BRAND.green)]),
    'lockup-horizontal-dark.svg': lockup(C.dark, BRAND.paper, BRAND.green),
    'lockup-horizontal-light.svg': lockup(C.light, BRAND.green, BRAND.paper),
    'mark.svg': svgDoc('0 0 100 100', [mark(BRAND.green)]),
    'mark-white.svg': svgDoc('0 0 100 100', [mark(BRAND.paper)]),
    'wordmark-dark.svg': wordmark(C.dark),
    'wordmark-light.svg': wordmark(C.light),
    'wordmark-mono.svg': wordmark(C.mono),
  };
}
