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

  it('the brand palette: ink on white with one green', () => {
    expect(tokens.brand).toEqual({
      ink: '#111917', paper: '#FFFFFF', page: '#F5F7F6', line: '#E3E8E6', muted: '#55625D',
      green: '#0B7A5C', greenLight: '#8FE0C4', greenSoft: '#E3F4EE',
    });
  });

  it('has all top-level keys', () => {
    for (const k of ['color','brand','font','type','radius','space','shadow','motion','teacherAccents','sections'])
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
      ['textMuted', 'surfaceSunken'], ['onPrimary', 'primary'], ['primaryText', 'primarySoft'], ['primaryText', 'surface'],
      ['ok', 'okSoft'], ['warn', 'warnSoft'], ['caution', 'cautionSoft'], ['caution', 'surface'],
      ['onWarnFill', 'warnFill'], ['onCautionFill', 'cautionFill'],
      ...['attendance', 'money', 'exam', 'homework', 'message', 'info'].map((k) => [k, `${k}Soft`] as [string, string]),
    ];
    it.each(pairs)('%s on %s >= 4.5', (fg, bg) => {
      expect(contrastRatio(c[fg], c[bg])).toBeGreaterThanOrEqual(4.5);
    });
  });

  it.each(Object.entries(tokens.teacherAccents))('accent %s >= 4.5', (_k, v: any) => {
    expect(contrastRatio(v.on, v.color)).toBeGreaterThanOrEqual(4.5);
  });

  it.each(Object.entries(tokens.sections))('section %s >= 4.5', (_k, v: any) => {
    expect(contrastRatio(v.on, v.color)).toBeGreaterThanOrEqual(4.5);
  });

  it('every section has its own colour', () => {
    const colours = Object.values<any>(tokens.sections).map((v) => v.color);
    expect(new Set(colours).size).toBe(colours.length);
  });

  // Green, amber and red always mean a state (present, late, absent), so a group is never amber or red.
  it('no teacher accent is the amber or red of a state', () => {
    for (const v of Object.values<any>(tokens.teacherAccents))
      for (const s of ['warnFill', 'cautionFill']) expect(v.color).not.toBe(tokens.color.light[s]);
  });

  it('contrastRatio known values', () => {
    expect(contrastRatio('#000000', '#FFFFFF')).toBe(21);
    expect(contrastRatio('#0B7A5C', '#FFFFFF').toFixed(2)).toBe('5.31');
  });
});
