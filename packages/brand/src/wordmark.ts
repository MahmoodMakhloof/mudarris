// Builds the «مدرّس» wordmark: El Messiri Bold shaped by HarfBuzz, every glyph an outlined
// path, with our own golden shadda (WORDMARK_SHADDA_D) over the ر instead of the font's
// U+0651, and the tracked Latin tagline MUDARRIS beneath. Variants: light, dark, mono,
// print, and the horizontal icon + wordmark lockups. All files are transparent (C10b).

import { fileURLToPath } from 'node:url';
import { HAIRLINE, SQUIRCLE, WORDMARK_SHADDA_D, WORDMARK_SHADDA_STROKE } from './geometry';
import { outlineStroke, pathBBox } from './outline';
import { fontMetrics, shapeToPaths, translatePath } from './shape';
import { champGradient, fitPath, fmt, hairlineRing, ICON_COLORS, onyxGradient, roundedRectPath, shaddaOutline, svgDoc } from './svg';

const font = (f: string) => fileURLToPath(new URL(`../fonts/${f}`, import.meta.url));

/** The bundled fonts (copies of packages/mudarris_design/fonts, SIL OFL 1.1). */
export const FONTS = {
  elMessiriBold: font('ElMessiri-Bold.ttf'),
  plexArabicLight: font('IBMPlexSansArabic-Light.ttf'),
} as const;

/**
 * Wordmark layout, in units of the Arabic font size (`size`).
 * v0: engineering master, designer may refine.
 */
export const WORDMARK = {
  /** Arabic font size in SVG user units. */
  size: 100,
  /** Shaped text: the shadda (U+0651) is NOT shaped; our golden mark replaces it. */
  text: 'مدرس',
  /** The cluster of the ر, which carries the shadda. */
  shaddaCluster: 2,
  /**
   * The shadda's 60-unit design box spans this fraction of the font size: 30 px at a
   * 62 px font in logo-c-colors.html (0.48).
   */
  shaddaBox: 0.48,
  /** WORDMARK_SHADDA_D is drawn in a 60×30 box. */
  shaddaBoxUnits: 60,
  /** Gap between the shadda's bottom edge and the ر's top, as a fraction of the font size. */
  shaddaLift: 0.06,
  tagline: 'MUDARRIS',
  /** Tagline font size as a fraction of the Arabic size. */
  taglineSize: 0.18,
  /** Tagline tracking, in em of the tagline size (CSS letter-spacing .32em). */
  taglineTracking: 0.32,
  /** Arabic ink bottom to tagline cap top, as a fraction of the Arabic size (mockup: 8 px gap). */
  taglineGap: 0.25,
  /** Padding around the ink bbox, per axis, as a fraction of that axis. */
  padding: 0.08,
  /** Lockup: icon height and icon-to-wordmark gap, as fractions of the font size (100 px icon at 62 px). */
  lockupIcon: 1.6,
  lockupGap: 0.4,
} as const;

type Fill = string;
type Colors = { letters: Fill; shadda: Fill; tagline: Fill };

/** Wordmark colours; a test pins them to tokens.json. */
export const WORDMARK_COLORS = {
  dark: { letters: '#F3E9D2', shadda: 'url(#mdr-champ)', tagline: '#D9B46A' },
  light: { letters: '#0A0A0B', shadda: '#A67C34', tagline: '#8A6A2C' },
  mono: { letters: '#0A0A0B', shadda: '#0A0A0B', tagline: '#0A0A0B' },
  // Two spot colours only: the tagline takes the gold spot.
  print: { letters: '#0A0A0B', shadda: '#A67C34', tagline: '#A67C34' },
} as const satisfies Record<string, Colors>;

type Box = { x0: number; y0: number; x1: number; y1: number };
const union = (a: Box, b: Box): Box => ({
  x0: Math.min(a.x0, b.x0),
  y0: Math.min(a.y0, b.y0),
  x1: Math.max(a.x1, b.x1),
  y1: Math.max(a.y1, b.y1),
});
const box = (b: { x: number; y: number; w: number; h: number }): Box => ({ x0: b.x, y0: b.y, x1: b.x + b.w, y1: b.y + b.h });

/** viewBox = the ink bbox plus `padding` of each axis on every side. */
function paddedViewBox(b: Box): string {
  const w = b.x1 - b.x0;
  const h = b.y1 - b.y0;
  const px = w * WORDMARK.padding;
  const py = h * WORDMARK.padding;
  return [b.x0 - px, b.y0 - py, w + 2 * px, h + 2 * py].map(fmt).join(' ');
}

type Layout = { letters: string; shadda: string; tagline: string; ink: Box; lettersInk: Box };

/** The wordmark geometry in one coordinate space: baseline at y = 0, the word starting at x = 0. */
export function wordmarkLayout(): Layout {
  const S = WORDMARK.size;
  const word = shapeToPaths(FONTS.elMessiriBold, WORDMARK.text, S);
  if (word.missing) throw new Error('wordmark: El Messiri lacks a glyph');
  const letters = word.glyphs.map((g) => g.d).join(' ');
  const lettersInk = word.glyphs.map((g) => box(g.bbox)).reduce(union);

  // The shadda: our outline, scaled from its 60-unit box, centred over the ر, lifted 6%.
  const r = word.glyphs.find((g) => g.cluster === WORDMARK.shaddaCluster);
  if (!r) throw new Error('wordmark: no glyph for the ر cluster');
  const raw = outlineStroke(WORDMARK_SHADDA_D, WORDMARK_SHADDA_STROKE);
  const rb = pathBBox(raw);
  const scale = (WORDMARK.shaddaBox * S) / WORDMARK.shaddaBoxUnits;
  const bottom = r.bbox.y - WORDMARK.shaddaLift * S;
  const shadda = fitPath(raw, rb.w * scale, r.bbox.x + r.bbox.w / 2, bottom - (rb.h * scale) / 2);

  // The tagline: tracked manually from the HarfBuzz advances, centred under the letters.
  const T = WORDMARK.taglineSize * S;
  const track = WORDMARK.taglineTracking * T;
  const tag = shapeToPaths(FONTS.plexArabicLight, WORDMARK.tagline, T);
  if (tag.missing) throw new Error('wordmark: Plex lacks a tagline glyph');
  const tagWidth = tag.advance + track * (tag.glyphs.length - 1); // no trailing tracking
  const tx = (lettersInk.x0 + lettersInk.x1) / 2 - tagWidth / 2;
  const ty = lettersInk.y1 + WORDMARK.taglineGap * S + fontMetrics(FONTS.plexArabicLight, T).capHeight;
  const tagParts: string[] = [];
  let tagInk: Box | null = null;
  tag.glyphs.forEach((g, i) => {
    const dx = tx + i * track;
    tagParts.push(translatePath(g.d, dx, ty));
    const b = box({ ...g.bbox, x: g.bbox.x + dx, y: g.bbox.y + ty });
    tagInk = tagInk ? union(tagInk, b) : b;
  });

  const sb = pathBBox(shadda);
  const ink = union(union(lettersInk, box(sb)), tagInk!);
  return { letters, shadda, tagline: tagParts.join(' '), ink, lettersInk };
}

const wordPaths = (L: Layout, c: Colors): string[] => [
  `<path d="${L.letters}" fill="${c.letters}"/>`,
  `<path d="${L.shadda}" fill="${c.shadda}"/>`,
  `<path d="${L.tagline}" fill="${c.tagline}"/>`,
];

/** The icon (as in icon.svg, 100-unit space), placed on the right of the wordmark (RTL order). */
function lockup(L: Layout, c: Colors): string {
  const S = WORDMARK.size;
  const k = (WORDMARK.lockupIcon * S) / 100;
  const x = L.ink.x1 + WORDMARK.lockupGap * S;
  const midY = (L.ink.y0 + L.ink.y1) / 2;
  const y = midY - 50 * k;
  const { x: sx, y: sy, w, h, r } = SQUIRCLE;
  // The icon's outer edge is the squircle, so the lockup ink spans it exactly.
  const iconBox: Box = { x0: x + sx * k, y0: y + sy * k, x1: x + (sx + w) * k, y1: y + (sy + h) * k };
  const icon = [
    `<g transform="translate(${fmt(x)} ${fmt(y)}) scale(${fmt(k)})">`,
    `<path d="${roundedRectPath(sx, sy, w, h, r)}" fill="url(#mdr-onyx)"/>`,
    `<path d="${hairlineRing()}" fill="url(#mdr-champ)" fill-opacity="${HAIRLINE.opacity}" fill-rule="evenodd"/>`,
    `<path d="${shaddaOutline()}" fill="url(#mdr-champ)"/>`,
    '</g>',
  ];
  return svgDoc(paddedViewBox(union(L.ink, iconBox)), [...wordPaths(L, c), ...icon], [champGradient(), onyxGradient()]);
}

/** Every wordmark and lockup SVG, filename -> file text. Deterministic. */
export function buildWordmarks(): Record<string, string> {
  const L = wordmarkLayout();
  const vb = paddedViewBox(L.ink);
  const C = WORDMARK_COLORS;
  if (ICON_COLORS.onyx !== C.light.letters) throw new Error('wordmark: onyx drifted from the icon palette');
  return {
    'lockup-horizontal-dark.svg': lockup(L, C.dark),
    'lockup-horizontal-light.svg': lockup(L, C.light),
    'wordmark-dark.svg': svgDoc(vb, wordPaths(L, C.dark), [champGradient()]),
    'wordmark-light.svg': svgDoc(vb, wordPaths(L, C.light)),
    'wordmark-mono.svg': svgDoc(vb, wordPaths(L, C.mono)),
    'wordmark-print.svg': svgDoc(vb, wordPaths(L, C.print)),
  };
}
