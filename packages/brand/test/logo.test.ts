import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { MARK_D, MARK_STROKES, SAFE_ZONE, WORD_BOX, WORD_D, WORD_KASRA_D } from '../src/geometry';
import { ADAPTIVE_CANVAS, BRAND, WORDMARK_COLORS } from '../src/palette';
import { buildSvgs, fitPath, pathBBox } from '../src/svg';
import { FORBIDDEN } from './forbidden';

const tokens = JSON.parse(readFileSync(new URL('../../tokens/tokens.json', import.meta.url), 'utf8'));
const svgs = buildSvgs();

describe('geometry', () => {
  it('the mark is one ring with one hole, on a flat line', () => {
    expect(MARK_D.match(/M/g)).toHaveLength(2);
    const b = pathBBox(MARK_D);
    expect(b.x).toBe(14);
    expect(b.y + b.h).toBeCloseTo(71, 1);
  });
  it('the drawable strokes cover the same box as the filled mark', () => {
    const { ring, line, width } = MARK_STROKES;
    const b = pathBBox(MARK_D);
    expect(ring.cx + ring.r + width / 2).toBeCloseTo(b.x + b.w, 1);
    expect(ring.cy - ring.r - width / 2).toBeCloseTo(b.y, 1);
    expect(line.y + width / 2).toBeCloseTo(b.y + b.h, 1);
    expect(line.x1).toBe(b.x);
  });
  it('the word and its kasra fill the word box, with room above that balances the kasra', () => {
    const w = pathBBox(WORD_D);
    const s = pathBBox(WORD_KASRA_D);
    expect(Math.min(w.x, s.x)).toBeCloseTo(0, 1);
    expect(w.y).toBeCloseTo(22, 1);
    expect(w.x + w.w).toBeCloseTo(WORD_BOX.w, 1);
    expect(s.y + s.h).toBeCloseTo(WORD_BOX.h, 1);
    expect(s.y + s.h / 2, 'the kasra sits under the letters').toBeGreaterThan(w.y + w.h);
  });
  it('fitPath centres an outline at the asked width', () => {
    const b = pathBBox(fitPath(MARK_D, 40, 50, 30));
    expect(b.w).toBeCloseTo(40, 1);
    expect(b.x + b.w / 2).toBeCloseTo(50, 1);
    expect(b.y + b.h / 2).toBeCloseTo(30, 1);
  });
});

describe('colours', () => {
  it('BRAND equals the brand block of tokens.json', () => {
    for (const [k, v] of Object.entries(BRAND)) expect(v, k).toBe(tokens.brand[k]);
  });
  it('the word is ink with a green kasra on light, white with a light one on dark', () => {
    expect(WORDMARK_COLORS.light).toEqual({ letters: BRAND.ink, kasra: BRAND.green });
    expect(WORDMARK_COLORS.dark).toEqual({ letters: BRAND.paper, kasra: BRAND.greenLight });
  });
});

describe('svg files', () => {
  it.each(Object.entries(svgs))('%s is self-contained vector paths with an Arabic name', (_, svg) => {
    expect(svg).not.toMatch(FORBIDDEN);
    expect(svg).not.toMatch(/Gradient|NaN|undefined/);
    expect(svg).toContain('role="img" aria-label="مدرِس"');
  });
  it('the adaptive mark stays inside the safe zone', () => {
    const b = pathBBox(/ d="([^"]+)"/.exec(svgs['adaptive-foreground.svg']!)![1]!);
    const lo = (ADAPTIVE_CANVAS * (1 - SAFE_ZONE)) / 2;
    expect(b.x).toBeGreaterThanOrEqual(lo);
    expect(b.x + b.w).toBeLessThanOrEqual(ADAPTIVE_CANVAS - lo);
  });
  it('is deterministic', () => expect(buildSvgs()).toEqual(svgs));
});
