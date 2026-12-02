// Pure SVG string helpers (no I/O, no WASM, no clipping): part of the root entry.

import { ARIA_LABEL, DESIGNER_NOTE, ICON_COLORS } from './palette';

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
