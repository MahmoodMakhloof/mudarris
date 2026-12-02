// Shapes text with HarfBuzz (harfbuzzjs, WASM) and returns the glyphs as outlined SVG paths.
//
// harfbuzzjs v1 initialises its WASM with a top-level await inside the module, so once
// this module is imported the shaper is ready and `shapeToPaths` can stay synchronous
// (preflight C9). One run is shaped with `guessSegmentProperties`: mixed-direction text
// is NOT bidi-reordered, and glyphs the font lacks are counted in `missing` (glyph id 0)
// so callers can fall back.

import { readFileSync } from 'node:fs';
import * as hb from 'harfbuzzjs';

export type ShapedGlyph = {
  /** Glyph id in the font (after contextual substitution). */
  id: number;
  /** Index of the source character (logical order). */
  cluster: number;
  /** Pen position of the glyph origin, in size units. */
  x: number;
  /** The glyph outline, absolute M/L/Q/C/Z, already placed at `x`, baseline at y = 0, Y down (SVG). */
  d: string;
  /** Ink bbox from the font's glyph extents, in the same space as `d`. */
  bbox: { x: number; y: number; w: number; h: number };
};

export type Shaped = {
  /** Glyphs in visual order (left to right). For RTL text the cluster ids decrease. */
  glyphs: ShapedGlyph[];
  /** Total advance width, in size units. */
  advance: number;
  /** Number of glyphs the font does not have (glyph id 0). */
  missing: number;
};

/** A font file: a filesystem path, a file: URL, or the font bytes themselves. */
export type FontSource = string | URL | Uint8Array;

type Loaded = { font: hb.Font; upem: number };
const byPath = new Map<string, Loaded>();
const byBytes = new WeakMap<Uint8Array, Loaded>();

function open(bytes: Uint8Array): Loaded {
  const face = new hb.Face(new hb.Blob(bytes));
  return { font: new hb.Font(face), upem: face.upem };
}

/** Loads (once) the font; the file is read on first use, never at import time. */
function load(src: FontSource): Loaded {
  if (src instanceof Uint8Array) {
    let f = byBytes.get(src);
    if (!f) byBytes.set(src, (f = open(src)));
    return f;
  }
  const key = typeof src === 'string' ? src : src.href;
  let f = byPath.get(key);
  if (!f) byPath.set(key, (f = open(readFileSync(src))));
  return f;
}

/** Round to 2 decimals; never print -0. */
export const round2 = (n: number): number => {
  const r = Math.round(n * 100) / 100;
  return Object.is(r, -0) ? 0 : r;
};

/** Transform every (x, y) pair of an absolute path written as "x,y" or "x y" pairs. */
export function mapPairs(d: string, f: (x: number, y: number) => [number, number]): string {
  const out: string[] = [];
  const re = /([MLQCZ])|(-?\d*\.?\d+(?:e[-+]?\d+)?)[ ,](-?\d*\.?\d+(?:e[-+]?\d+)?)/gi;
  let at = 0;
  // Loud failure: anything the regex skips (other commands, a lone number) is an error.
  const gap = (to: number) => {
    if (!/^[\s,]*$/.test(d.slice(at, to))) throw new Error(`mapPairs: unparsed path data "${d.slice(at, to).trim()}" in "${d.slice(0, 60)}"`);
  };
  for (const m of d.matchAll(re)) {
    gap(m.index!);
    at = m.index! + m[0].length;
    if (m[1]) {
      if (m[1] !== m[1].toUpperCase()) throw new Error(`mapPairs: relative command "${m[1]}" (absolute paths only)`);
      out.push(m[1]);
    } else {
      const [x, y] = f(Number(m[2]), Number(m[3]));
      out.push(`${round2(x)} ${round2(y)}`);
    }
  }
  gap(d.length);
  return out.join(' ').replace(/([MLQCZ]) /g, '$1');
}

/** Translate an absolute path (as produced by `shapeToPaths`). */
export const translatePath = (d: string, dx: number, dy: number): string => mapPairs(d, (x, y) => [x + dx, y + dy]);

/** Font metrics scaled to `sizeUnits` (Y up, as in the font). */
export function fontMetrics(fontPath: FontSource, sizeUnits: number): { capHeight: number; ascender: number; descender: number } {
  const { font, upem } = load(fontPath);
  const k = sizeUnits / upem;
  return {
    capHeight: font.getMetricPositionWithFallback(hb.MetricsTag.CAP_HEIGHT) * k,
    ascender: font.getMetricPositionWithFallback(hb.MetricsTag.HORIZONTAL_ASCENDER) * k,
    descender: font.getMetricPositionWithFallback(hb.MetricsTag.HORIZONTAL_DESCENDER) * k,
  };
}

/**
 * Shape `text` with the font `fontPath` (path, file URL or bytes) and return each glyph as a filled path in SVG
 * space: font size `sizeUnits`, the run starting at x = 0, baseline at y = 0, Y down.
 */
export function shapeToPaths(fontPath: FontSource, text: string, sizeUnits: number): Shaped {
  const { font, upem } = load(fontPath);
  const k = sizeUnits / upem;
  const buf = new hb.Buffer();
  buf.addText(text);
  buf.guessSegmentProperties();
  hb.shape(font, buf);
  const infos = buf.getGlyphInfos();
  const pos = buf.getGlyphPositions();

  let pen = 0;
  let missing = 0;
  const glyphs: ShapedGlyph[] = infos.map((info, i) => {
    const id = info.codepoint; // a glyph id after shaping, despite the name
    if (id === 0) missing++;
    const p = pos[i]!;
    const ox = (pen + p.xOffset) * k;
    const oy = p.yOffset * k;
    const d = mapPairs(font.glyphToPath(id), (x, y) => [ox + x * k, -(oy + y * k)]);
    const e = font.glyphExtents(id);
    const bbox = e
      ? { x: round2(ox + e.xBearing * k), y: round2(-(oy + e.yBearing * k)), w: round2(e.width * k), h: round2(-e.height * k) }
      : { x: round2(ox), y: 0, w: 0, h: 0 };
    pen += p.xAdvance;
    return { id, cluster: info.cluster, x: round2(ox), d, bbox };
  });
  return { glyphs, advance: round2(pen * k), missing };
}
