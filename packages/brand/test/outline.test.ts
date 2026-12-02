import { describe, expect, it } from 'vitest';
import { Resvg } from '@resvg/resvg-js';
import { outlineStroke, pathBBox } from '../src/outline';
import {
  HAIRLINE,
  SAFE_ZONE,
  SHADDA_D,
  SHADDA_STROKE,
  SQUIRCLE,
  WORDMARK_SHADDA_D,
  WORDMARK_SHADDA_STROKE,
} from '../src/geometry';

type Pt = [number, number];

/** Parse an `M…L…Z` outline into rings of points. */
function rings(d: string): Pt[][] {
  const out: Pt[][] = [];
  for (const sub of d.split('M').filter((s) => s.trim())) {
    expect(sub.trim().endsWith('Z')).toBe(true);
    const nums = sub.replace(/[LZ]/g, ' ').trim().split(/[\s,]+/).map(Number);
    const ring: Pt[] = [];
    for (let i = 0; i < nums.length; i += 2) ring.push([nums[i], nums[i + 1]]);
    out.push(ring);
  }
  return out;
}

function signedArea(r: Pt[]): number {
  let a = 0;
  for (let i = 0; i < r.length; i++) {
    const [x1, y1] = r[i];
    const [x2, y2] = r[(i + 1) % r.length];
    a += x1 * y2 - x2 * y1;
  }
  return a / 2;
}

const SCALE = 10;

/** Render a 100×100-space SVG body at 10× and return the RGBA pixels. */
function render(body: string): { px: Uint8Array; w: number; h: number } {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100">${body}</svg>`;
  const img = new Resvg(svg, { fitTo: { mode: 'zoom', value: SCALE } }).render();
  return { px: img.pixels as Uint8Array, w: img.width, h: img.height };
}

function alphaBBox({ px, w, h }: { px: Uint8Array; w: number; h: number }) {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (let y = 0; y < h; y++)
    for (let x = 0; x < w; x++)
      if (px[(y * w + x) * 4 + 3] >= 128) {
        x0 = Math.min(x0, x); y0 = Math.min(y0, y);
        x1 = Math.max(x1, x + 1); y1 = Math.max(y1, y + 1);
      }
  return { x0, y0, x1, y1 };
}

describe('geometry', () => {
  it('matches the approved option C mockup values', () => {
    expect(SHADDA_D).toBe('M27 58 C33 43,40 43,42 56 C44 43,52 43,54 56 C56 43,64 41,73 49');
    expect(SHADDA_STROKE).toBe(7);
    expect(SQUIRCLE).toEqual({ x: 2, y: 2, w: 96, h: 96, r: 24 });
    expect(HAIRLINE).toEqual({ inset: 0.5, width: 1, opacity: 0.35 });
    expect(WORDMARK_SHADDA_D).toBe('M4 24 C10 8,16 8,18 22 C20 8,28 8,30 22 C32 8,40 6,56 14');
    expect(WORDMARK_SHADDA_STROKE).toBe(5);
    expect(SAFE_ZONE).toBe(66 / 108);
  });
});

describe('outlineStroke', () => {
  it('outlines a straight line with round caps', () => {
    const b = pathBBox(outlineStroke('M0 0 L10 0', 2));
    expect(b.x).toBeCloseTo(-1, 1);
    expect(b.y).toBeCloseTo(-1, 1);
    expect(b.w).toBeCloseTo(12, 1);
    expect(b.h).toBeCloseTo(2, 1);
    for (const [k, v] of Object.entries({ x: -1, y: -1, w: 12, h: 2 }))
      expect(Math.abs(b[k as keyof typeof b] - v)).toBeLessThanOrEqual(0.05);
  });

  it('outlines the shadda as exactly one outer ring with no holes', () => {
    const d = outlineStroke(SHADDA_D, SHADDA_STROKE);
    const rs = rings(d);
    expect(rs).toHaveLength(1);
    // polygon-clipping emits exterior rings counter-clockwise (positive signed area).
    expect(signedArea(rs[0])).toBeGreaterThan(0);
    expect(d).toMatch(/^M[^M]+Z$/);
  });

  it('matches the resvg stroke bbox within 1 px at 10x', () => {
    const outline = outlineStroke(SHADDA_D, SHADDA_STROKE);
    const stroke = alphaBBox(
      render(`<path d="${SHADDA_D}" fill="none" stroke="#000" stroke-width="${SHADDA_STROKE}" stroke-linecap="round" stroke-linejoin="round"/>`),
    );
    const b = pathBBox(outline);
    expect(Math.abs(b.x * SCALE - stroke.x0)).toBeLessThanOrEqual(1);
    expect(Math.abs(b.y * SCALE - stroke.y0)).toBeLessThanOrEqual(1);
    expect(Math.abs((b.x + b.w) * SCALE - stroke.x1)).toBeLessThanOrEqual(1);
    expect(Math.abs((b.y + b.h) * SCALE - stroke.y1)).toBeLessThanOrEqual(1);
  });

  it('renders with no interior holes, even under the even-odd rule', () => {
    const outline = outlineStroke(SHADDA_D, SHADDA_STROKE);
    const stroke = render(`<path d="${SHADDA_D}" fill="none" stroke="#000" stroke-width="${SHADDA_STROKE}" stroke-linecap="round" stroke-linejoin="round"/>`);
    const fill = render(`<path d="${outline}" fill="#000" fill-rule="evenodd"/>`);
    let missing = 0, extra = 0;
    for (let i = 3; i < stroke.px.length; i += 4) {
      if (stroke.px[i] === 255 && fill.px[i] < 128) missing++;
      if (stroke.px[i] === 0 && fill.px[i] >= 128) extra++;
    }
    expect(missing).toBe(0);
    expect(extra).toBe(0);
  });

  it('emits no NaN and at most 2 decimals per number', () => {
    for (const [d, w] of [[SHADDA_D, SHADDA_STROKE], [WORDMARK_SHADDA_D, WORDMARK_SHADDA_STROKE]] as const) {
      const out = outlineStroke(d, w);
      expect(out).not.toMatch(/NaN|Infinity/);
      const nums = out.match(/-?[\d.]+/g) ?? [];
      expect(nums.length).toBeGreaterThan(20);
      for (const n of nums) expect(n).toMatch(/^-?\d+(\.\d{1,2})?$/);
      expect(rings(out)).toHaveLength(1);
    }
  });

  it('is deterministic', () => {
    expect(outlineStroke(SHADDA_D, SHADDA_STROKE)).toBe(outlineStroke(SHADDA_D, SHADDA_STROKE));
    expect(outlineStroke(WORDMARK_SHADDA_D, WORDMARK_SHADDA_STROKE, { tolerance: 0.25 })).toBe(
      outlineStroke(WORDMARK_SHADDA_D, WORDMARK_SHADDA_STROKE),
    );
  });
});

describe('pathBBox', () => {
  it('measures line and cubic paths including curve extrema', () => {
    expect(pathBBox('M0 0 L10 5 L-2 3 Z')).toEqual({ x: -2, y: 0, w: 12, h: 5 });
    const b = pathBBox('M0 0 C0 10,10 10,10 0');
    expect(b.x).toBe(0);
    expect(b.w).toBe(10);
    expect(b.h).toBeCloseTo(7.5, 6);
  });
});
