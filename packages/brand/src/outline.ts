import { svgPathProperties } from 'svg-path-properties';
import * as pcNs from 'polygon-clipping';
import type { MultiPolygon, Pair, Polygon } from 'polygon-clipping';

// polygon-clipping's ESM build has only a default export, while its typings declare named ones.
const pc = ((pcNs as unknown as { default?: typeof pcNs }).default ?? pcNs) as typeof pcNs;

type Pt = [number, number];
type Segment = { d: string; p0: Pt; p1: Pt };

const CIRCLE_VERTICES = 48;
const COLLINEAR_DEG = 0.5;

/** Tokenise an absolute M/L/C/Z path (the only commands our geometry uses). */
function tokens(d: string): (string | number)[] {
  const re = /[A-Za-z]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?/g;
  return (d.match(re) ?? []).map((t) => (/[A-Za-z]/.test(t) ? t : Number(t)));
}

type Cmd = { op: 'M' | 'L' | 'C' | 'Z'; pts: Pt[] };

function parse(d: string): Cmd[] {
  const tk = tokens(d);
  const cmds: Cmd[] = [];
  let i = 0;
  let op: string | null = null;
  const num = (): number => {
    const v = tk[i++];
    if (typeof v !== 'number') throw new Error(`outline: expected a number in "${d}"`);
    return v;
  };
  while (i < tk.length) {
    if (typeof tk[i] === 'string') op = tk[i++] as string;
    if (op === 'Z') {
      cmds.push({ op: 'Z', pts: [] });
      op = null;
      continue;
    }
    const arity = op === 'M' || op === 'L' ? 1 : op === 'C' ? 3 : -1;
    if (arity < 0) throw new Error(`outline: unsupported command "${op}" (absolute M/L/C/Z only)`);
    const pts: Pt[] = [];
    for (let k = 0; k < arity; k++) pts.push([num(), num()]);
    cmds.push({ op: op as Cmd['op'], pts });
    if (op === 'M') op = 'L'; // implicit lineto after moveto
  }
  return cmds;
}

/** Split a path into its line and cubic segments. */
function segments(d: string): Segment[] {
  const segs: Segment[] = [];
  let cur: Pt = [0, 0];
  let start: Pt = [0, 0];
  const f = (p: Pt) => `${p[0]} ${p[1]}`;
  for (const c of parse(d)) {
    if (c.op === 'M') {
      cur = start = c.pts[0];
    } else if (c.op === 'L' || c.op === 'Z') {
      const p1 = c.op === 'L' ? c.pts[0] : start;
      if (p1[0] !== cur[0] || p1[1] !== cur[1]) segs.push({ d: `M${f(cur)} L${f(p1)}`, p0: cur, p1 });
      cur = p1;
    } else {
      const p1 = c.pts[2];
      segs.push({ d: `M${f(cur)} C${c.pts.map(f).join(',')}`, p0: cur, p1 });
      cur = p1;
    }
  }
  return segs;
}

function circle([cx, cy]: Pt, r: number): Polygon {
  const ring: Pair[] = [];
  for (let k = 0; k < CIRCLE_VERTICES; k++) {
    const a = (2 * Math.PI * k) / CIRCLE_VERTICES;
    ring.push([cx + r * Math.cos(a), cy + r * Math.sin(a)]);
  }
  ring.push(ring[0]);
  return [ring];
}

/**
 * The ribbon of one segment, offset ±hw along the normal at every sample.
 * It is emitted as one quad per sample step instead of a single ring: on a bend tighter than
 * the half-width the inner offset folds back on itself, and a single self-intersecting ring
 * would leave a hole there. A folded quad is a bow-tie whose two triangles are both swept by
 * the stroke, so the union stays exact.
 */
function ribbon(seg: Segment, hw: number, tolerance: number): Polygon[] {
  const props = new svgPathProperties(seg.d);
  const len = props.getTotalLength();
  const n = Math.max(1, Math.ceil(len / tolerance));
  const left: Pt[] = [];
  const right: Pt[] = [];
  for (let k = 0; k <= n; k++) {
    const s = (len * k) / n;
    const p = props.getPointAtLength(s);
    const t = props.getTangentAtLength(s);
    const tl = Math.hypot(t.x, t.y) || 1;
    const nx = -t.y / tl;
    const ny = t.x / tl;
    left.push([p.x + nx * hw, p.y + ny * hw]);
    right.push([p.x - nx * hw, p.y - ny * hw]);
  }
  const quads: Polygon[] = [];
  for (let k = 0; k < n; k++) {
    quads.push([[left[k], left[k + 1], right[k + 1], right[k], left[k]]]);
  }
  return quads;
}

/** Drop vertices where the path turns by less than COLLINEAR_DEG. */
function simplify(ring: Pt[]): Pt[] {
  let pts = ring.slice();
  const minSin = Math.sin((COLLINEAR_DEG * Math.PI) / 180);
  let changed = true;
  while (changed && pts.length > 3) {
    changed = false;
    const out: Pt[] = [];
    for (let i = 0; i < pts.length; i++) {
      const a = out.length ? out[out.length - 1] : pts[(i - 1 + pts.length) % pts.length];
      const b = pts[i];
      const c = pts[(i + 1) % pts.length];
      const ux = b[0] - a[0], uy = b[1] - a[1];
      const vx = c[0] - b[0], vy = c[1] - b[1];
      const lu = Math.hypot(ux, uy), lv = Math.hypot(vx, vy);
      if (lu === 0 || lv === 0) {
        changed = true;
        continue;
      }
      const cross = (ux * vy - uy * vx) / (lu * lv);
      const dot = ux * vx + uy * vy;
      if (Math.abs(cross) < minSin && dot > 0) {
        changed = true;
        continue;
      }
      out.push(b);
    }
    pts = out;
  }
  return pts;
}

function fmt(v: number): string {
  const r = Math.round(v * 100) / 100;
  return String(Object.is(r, -0) ? 0 : r);
}

function roundRing(ring: Pt[]): Pt[] {
  const out: Pt[] = [];
  for (const [x, y] of ring) {
    const p: Pt = [Number(fmt(x)), Number(fmt(y))];
    const last = out[out.length - 1];
    if (!last || last[0] !== p[0] || last[1] !== p[1]) out.push(p);
  }
  if (out.length > 1 && out[0][0] === out[out.length - 1][0] && out[0][1] === out[out.length - 1][1]) out.pop();
  return out;
}

function toPath(mp: MultiPolygon): string {
  const parts: string[] = [];
  for (const poly of mp) {
    for (const closed of poly) {
      const open = closed.slice(0, -1) as Pt[]; // polygon-clipping repeats the first point
      const ring = roundRing(simplify(open));
      if (ring.length < 3) continue;
      parts.push(`M${ring.map(([x, y]) => `${fmt(x)} ${fmt(y)}`).join(' L')} Z`);
    }
  }
  return parts.join(' ');
}

/**
 * Outline the round-capped, round-joined stroke of `d` at `width` into a filled path
 * (`M…L…Z`, fill-rule nonzero). Deterministic, numbers rounded to 2 decimals.
 */
export function outlineStroke(d: string, width: number, opts: { tolerance?: number } = {}): string {
  const tolerance = opts.tolerance ?? 0.25;
  if (!(width > 0) || !(tolerance > 0)) throw new Error('outline: width and tolerance must be > 0');
  const hw = width / 2;
  const segs = segments(d);
  if (segs.length === 0) throw new Error(`outline: no segments in "${d}"`);
  const shapes: Polygon[] = [];
  for (const seg of segs) shapes.push(...ribbon(seg, hw, tolerance));
  // A disc at every segment endpoint acts as the round cap or the round join.
  const ends: Pt[] = [segs[0].p0, ...segs.map((s) => s.p1)];
  for (const p of ends) shapes.push(circle(p, hw));
  const [first, ...rest] = shapes;
  return toPath(pc.union(first, ...rest));
}

/** Tight bounding box of an absolute M/L/C/Z path, including cubic extrema. */
export function pathBBox(d: string): { x: number; y: number; w: number; h: number } {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  const add = ([x, y]: Pt) => {
    x0 = Math.min(x0, x); y0 = Math.min(y0, y);
    x1 = Math.max(x1, x); y1 = Math.max(y1, y);
  };
  let cur: Pt = [0, 0];
  let start: Pt = [0, 0];
  for (const c of parse(d)) {
    if (c.op === 'M') {
      cur = start = c.pts[0];
      add(cur);
    } else if (c.op === 'L') {
      cur = c.pts[0];
      add(cur);
    } else if (c.op === 'Z') {
      cur = start;
    } else {
      const [p1, p2, p3] = c.pts;
      add(p3);
      for (const t of cubicExtrema(cur, p1, p2, p3)) add(cubicAt(cur, p1, p2, p3, t));
      cur = p3;
    }
  }
  if (x0 === Infinity) throw new Error(`pathBBox: empty path "${d}"`);
  return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
}

function cubicAt(p0: Pt, p1: Pt, p2: Pt, p3: Pt, t: number): Pt {
  const u = 1 - t;
  const f = (k: 0 | 1) => u * u * u * p0[k] + 3 * u * u * t * p1[k] + 3 * u * t * t * p2[k] + t * t * t * p3[k];
  return [f(0), f(1)];
}

/** Parameter values in (0,1) where a cubic's x or y derivative is zero. */
function cubicExtrema(p0: Pt, p1: Pt, p2: Pt, p3: Pt): number[] {
  const ts: number[] = [];
  for (const k of [0, 1] as const) {
    const a = -p0[k] + 3 * p1[k] - 3 * p2[k] + p3[k];
    const b = 2 * (p0[k] - 2 * p1[k] + p2[k]);
    const c = p1[k] - p0[k];
    if (Math.abs(a) < 1e-12) {
      if (Math.abs(b) > 1e-12) ts.push(-c / b);
    } else {
      const disc = b * b - 4 * a * c;
      if (disc >= 0) {
        const s = Math.sqrt(disc);
        ts.push((-b + s) / (2 * a), (-b - s) / (2 * a));
      }
    }
  }
  return ts.filter((t) => t > 0 && t < 1);
}
