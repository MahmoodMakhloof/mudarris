// Builds the outlined icon SVG set from the geometry in ./geometry.ts.
// Every shape is a filled path (no stroke, text, style or external reference), so
// the files render identically in browsers, resvg, Android and design tools.

import { HAIRLINE, SAFE_ZONE, SHADDA_D, SHADDA_STROKE, SQUIRCLE } from './geometry';
import { outlineStroke, pathBBox } from './outline';

/**
 * Brand colours used by the icons. They mirror `packages/tokens/tokens.json`
 * (`brand` and `gradient`), which the Global Constraints fix forever; a test
 * asserts the two stay equal. Kept local so `@mudarris/brand` does not import tokens.
 */
export const ICON_COLORS = {
  onyx: '#0A0A0B',
  ivory: '#FAF7F0',
  champagne: '#D9B46A',
  champagneStops: [
    ['#F6E7C1', 0],
    ['#D9B46A', 0.45],
    ['#A67C34', 1],
  ],
  onyxRadial: { cx: 0.3, cy: 0.2, r: 1, stops: [['#26262A', 0], ['#0A0A0B', 1]] },
} as const;

export const DESIGNER_NOTE = '<!-- v0: engineering master, designer may refine -->';
export const ARIA_LABEL = 'مدرّس';

/** Android adaptive icon canvas (dp). The safe zone is SAFE_ZONE of it. */
export const ADAPTIVE_CANVAS = 108;
/** The adaptive foreground shadda spans half the canvas, inside the safe zone. */
export const ADAPTIVE_MARK_WIDTH = ADAPTIVE_CANVAS / 2;
if (ADAPTIVE_MARK_WIDTH > ADAPTIVE_CANVAS * SAFE_ZONE) throw new Error('svg: adaptive mark wider than the safe zone');

export const FAVICON = { size: 32, r: 7, markWidth: 0.7 } as const;

export const fmt = (n: number): string => {
  const r = Math.round(n * 100) / 100;
  return Object.is(r, -0) ? '0' : String(r);
};

/** A rounded rectangle as an absolute path (arcs for the corners). */
export function roundedRectPath(x: number, y: number, w: number, h: number, r: number): string {
  const [x0, y0, x1, y1] = [x, y, x + w, y + h];
  const a = `A${fmt(r)} ${fmt(r)} 0 0 1`;
  return [
    `M${fmt(x0 + r)} ${fmt(y0)}`,
    `L${fmt(x1 - r)} ${fmt(y0)}`,
    `${a} ${fmt(x1)} ${fmt(y0 + r)}`,
    `L${fmt(x1)} ${fmt(y1 - r)}`,
    `${a} ${fmt(x1 - r)} ${fmt(y1)}`,
    `L${fmt(x0 + r)} ${fmt(y1)}`,
    `${a} ${fmt(x0)} ${fmt(y1 - r)}`,
    `L${fmt(x0)} ${fmt(y0 + r)}`,
    `${a} ${fmt(x0 + r)} ${fmt(y0)}`,
    'Z',
  ].join(' ');
}

/** Map every point of an absolute M/L/Z path through `f`, rounding to 2 decimals. */
function mapPoints(d: string, f: (x: number, y: number) => [number, number]): string {
  return d.replace(/(-?\d+(?:\.\d+)?)[ ,](-?\d+(?:\.\d+)?)/g, (_, xs: string, ys: string) => {
    const [x, y] = f(Number(xs), Number(ys));
    return `${fmt(x)} ${fmt(y)}`;
  });
}

/** Scale an M/L/Z outline uniformly so its bbox is `width` wide and centred on (cx, cy). */
export function fitPath(d: string, width: number, cx: number, cy: number): string {
  if (/[^MLZ0-9.\s,-]/.test(d)) throw new Error('svg: fitPath expects an absolute M/L/Z path');
  const b = pathBBox(d);
  const s = width / b.w;
  const bx = b.x + b.w / 2;
  const by = b.y + b.h / 2;
  return mapPoints(d, (x, y) => [(x - bx) * s + cx, (y - by) * s + cy]);
}

export const champGradient = (): string =>
  `<linearGradient id="mdr-champ" x1="0" y1="0" x2="1" y2="1">${ICON_COLORS.champagneStops
    .map(([c, o]) => `<stop offset="${o}" stop-color="${c}"/>`)
    .join('')}</linearGradient>`;

export const onyxGradient = (): string => {
  const g = ICON_COLORS.onyxRadial;
  return `<radialGradient id="mdr-onyx" cx="${g.cx}" cy="${g.cy}" r="${g.r}">${g.stops
    .map(([c, o]) => `<stop offset="${o}" stop-color="${c}"/>`)
    .join('')}</radialGradient>`;
};

export function svgDoc(viewBox: string, body: string[], defs: string[] = []): string {
  const lines = [
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${viewBox}" role="img" aria-label="${ARIA_LABEL}">`,
    DESIGNER_NOTE,
  ];
  if (defs.length) lines.push(`<defs>${defs.join('')}</defs>`);
  lines.push(...body, '</svg>', '');
  return lines.join('\n');
}

/** The shadda outline in the 100×100 icon space. */
export function shaddaOutline(): string {
  return outlineStroke(SHADDA_D, SHADDA_STROKE);
}

/** The hairline as a filled ring: the tile minus the tile inset by the hairline width. */
export function hairlineRing(): string {
  const { x, y, w, h, r } = SQUIRCLE;
  const outer = HAIRLINE.inset - HAIRLINE.width / 2;
  const inner = HAIRLINE.inset + HAIRLINE.width / 2;
  return [
    roundedRectPath(x + outer, y + outer, w - 2 * outer, h - 2 * outer, r - outer),
    roundedRectPath(x + inner, y + inner, w - 2 * inner, h - 2 * inner, r - inner),
  ].join(' ');
}

/** Every icon SVG, filename -> file text. Deterministic. */
export function buildIcons(): Record<string, string> {
  const shadda = shaddaOutline();
  const ring = hairlineRing();
  const { x, y, w, h, r } = SQUIRCLE;
  const tile = roundedRectPath(x, y, w, h, r);
  const C = ICON_COLORS;

  const half = ADAPTIVE_CANVAS / 2;
  const adaptive = fitPath(shadda, ADAPTIVE_MARK_WIDTH, half, half);
  const fav = FAVICON.size;
  const favShadda = fitPath(shadda, fav * FAVICON.markWidth, fav / 2, fav / 2);
  const box = pathBBox(shadda);
  const tight = [Math.floor(box.x), Math.floor(box.y)];
  const tightBox = `${tight[0]} ${tight[1]} ${Math.ceil(box.x + box.w) - tight[0]!} ${Math.ceil(box.y + box.h) - tight[1]!}`;
  const av = `0 0 ${ADAPTIVE_CANVAS} ${ADAPTIVE_CANVAS}`;

  const mono = (hex: string) =>
    svgDoc('0 0 100 100', [
      `<path d="${ring}" fill="${hex}" fill-rule="evenodd"/>`,
      `<path d="${shadda}" fill="${hex}"/>`,
    ]);

  const out: Record<string, string> = {
    'adaptive-background.svg': svgDoc(
      av,
      [`<rect x="0" y="0" width="${ADAPTIVE_CANVAS}" height="${ADAPTIVE_CANVAS}" fill="url(#mdr-onyx)"/>`],
      [onyxGradient()],
    ),
    'adaptive-foreground.svg': svgDoc(av, [`<path d="${adaptive}" fill="url(#mdr-champ)"/>`], [champGradient()]),
    'adaptive-monochrome.svg': svgDoc(av, [`<path d="${adaptive}" fill="#000000"/>`]),
    'favicon.svg': svgDoc(`0 0 ${fav} ${fav}`, [
      `<rect x="0" y="0" width="${fav}" height="${fav}" rx="${FAVICON.r}" fill="${C.onyx}"/>`,
      `<path d="${favShadda}" fill="${C.champagne}"/>`,
    ]),
    'icon-mono-dark.svg': mono(C.onyx),
    'icon-mono-light.svg': mono(C.ivory),
    'icon.svg': svgDoc(
      '0 0 100 100',
      [
        `<path d="${tile}" fill="url(#mdr-onyx)"/>`,
        `<path d="${ring}" fill="url(#mdr-champ)" fill-opacity="${HAIRLINE.opacity}" fill-rule="evenodd"/>`,
        `<path d="${shadda}" fill="url(#mdr-champ)"/>`,
      ],
      [champGradient(), onyxGradient()],
    ),
    'shadda-gold.svg': svgDoc(tightBox, [`<path d="${shadda}" fill="url(#mdr-champ)"/>`], [champGradient()]),
  };
  return out;
}
