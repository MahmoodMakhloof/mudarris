import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import Ajv2020 from 'ajv/dist/2020.js';
import { contrastRatio } from '../src/contrast';

const load = (f: string) =>
  JSON.parse(readFileSync(new URL(`../${f}`, import.meta.url), 'utf8'));
const tokens = load('tokens.json');
const schema = load('tokens.schema.json');

describe('tokens', () => {
  it('schema valid', () => {
    const ajv = new Ajv2020({ allErrors: true, strict: false });
    const ok = ajv.validate(schema, tokens);
    expect(ajv.errors ?? []).toEqual([]);
    expect(ok).toBe(true);
  });

  it('spec palette verbatim', () => {
    expect(tokens.brand).toEqual({
      onyx: '#0A0A0B', onyx2: '#161618', ivory: '#FAF7F0', paper: '#FFFFFF',
      hairline: '#ECE6DA', muted: '#77716A', goldSolid: '#C9A45C',
      champagneLight: '#F6E7C1', champagne: '#D9B46A', champagneDeep: '#A67C34',
      ok: '#2F7D5B', brick: '#B5542F',
    });
  });

  it('has all top-level keys', () => {
    for (const k of ['color','gradient','brand','font','type','radius','space','shadow','motion','teacherAccents'])
      expect(tokens).toHaveProperty(k);
  });

  it('every type entry has letterSpacing 0 (Arabic joins, ruling P0-LS)', () => {
    const entries = Object.entries<any>(tokens.type);
    expect(entries.length).toBeGreaterThan(0);
    for (const [k, v] of entries) expect([k, v.letterSpacing]).toEqual([k, 0]);
  });

  it('schema rejects a type entry without letterSpacing or with non-zero spacing', () => {
    const ajv = new Ajv2020({ allErrors: true, strict: false });
    const validate = ajv.compile(schema);
    const clone = () => JSON.parse(JSON.stringify(tokens));
    const missing = clone();
    delete missing.type.body.letterSpacing;
    expect(validate(missing)).toBe(false);
    const spaced = clone();
    spaced.type.body.letterSpacing = 0.25;
    expect(validate(spaced)).toBe(false);
  });

  it('light and dark have identical key sets', () => {
    expect(Object.keys(tokens.color.dark).sort()).toEqual(Object.keys(tokens.color.light).sort());
  });

  describe.each(['light', 'dark'] as const)('contrast %s', (mode) => {
    const c = tokens.color[mode];
    const pairs: [string, string][] = [
      ['text', 'bg'], ['textMuted', 'bg'], ['textMuted', 'surface'],
      ['onGold', 'gold'], ['ok', 'okSoft'], ['warn', 'warnSoft'], ['goldText', 'surface'],
    ];
    it.each(pairs)('%s on %s >= 4.5', (fg, bg) => {
      expect(contrastRatio(c[fg], c[bg])).toBeGreaterThanOrEqual(4.5);
    });
  });

  it.each(Object.entries(tokens.teacherAccents))('accent %s >= 4.5', (_k, v: any) => {
    expect(contrastRatio(v.on, v.color)).toBeGreaterThanOrEqual(4.5);
  });

  it('contrastRatio known values', () => {
    expect(contrastRatio('#000000', '#FFFFFF')).toBe(21);
    expect(contrastRatio('#77716A', '#FAF7F0').toFixed(2)).toBe('4.51');
  });
});
