// Pure SVG string helpers (no I/O): part of the root entry.

import { ARIA_LABEL } from './palette';

export const fmt = (n: number): string => {
  const r = Math.round(n * 100) / 100;
  return Object.is(r, -0) ? '0' : String(r);
};

export type BBox = { x: number; y: number; w: number; h: number };

/** Every coordinate pair of an absolute M/L/Z path. */
function pairs(d: string): [number, number][] {
  if (/[^MLZ0-9.\s,-]/.test(d)) throw new Error('svg: expected an absolute M/L/Z path');
  const n = (d.match(/-?\d+(?:\.\d+)?/g) ?? []).map(Number);
  return Array.from({ length: n.length / 2 }, (_, i) => [n[2 * i]!, n[2 * i + 1]!]);
}

export function pathBBox(d: string): BBox {
  const p = pairs(d);
  const xs = p.map(([x]) => x);
  const ys = p.map(([, y]) => y);
  const [x, y] = [Math.min(...xs), Math.min(...ys)];
  return { x, y, w: Math.max(...xs) - x, h: Math.max(...ys) - y };
}

/** Scale an outline uniformly so its bbox is `width` wide and centred on (cx, cy). */
export function fitPath(d: string, width: number, cx: number, cy: number): string {
  const b = pathBBox(d);
  const s = width / b.w;
  return d.replace(/(-?\d+(?:\.\d+)?)[ ,](-?\d+(?:\.\d+)?)/g, (_, x: string, y: string) =>
    `${fmt((Number(x) - b.x - b.w / 2) * s + cx)} ${fmt((Number(y) - b.y - b.h / 2) * s + cy)}`);
}

export function svgDoc(viewBox: string, body: string[]): string {
  return [`<svg xmlns="http://www.w3.org/2000/svg" viewBox="${viewBox}" role="img" aria-label="${ARIA_LABEL}">`, ...body, '</svg>', ''].join('\n');
}
