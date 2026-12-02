import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { ACCENT_HEX, ACCENTS } from './accents';
import { ACCENTS as COMMAND_ACCENTS } from './profile.commands';

// Same relative depth as the plan's test/settings location (preflight C6): repo root packages/tokens.
const TOKENS = join(__dirname, '../../../../packages/tokens/tokens.json');

describe('teacher accents', () => {
  it('ACCENTS are the 8 keys, each with a #RRGGBB colour in ACCENT_HEX', () => {
    expect(ACCENTS).toEqual(['champagne', 'sapphire', 'emerald', 'ruby', 'amethyst', 'teal', 'copper', 'graphite']);
    expect(COMMAND_ACCENTS).toBe(ACCENTS);
    expect(Object.keys(ACCENT_HEX)).toEqual([...ACCENTS]);
    for (const hex of Object.values(ACCENT_HEX)) expect(hex).toMatch(/^#[0-9A-F]{6}$/);
  });

  // packages/tokens arrives with Phase 0 (preflight C10); until then this check is skipped, not faked.
  (existsSync(TOKENS) ? it : it.skip)('match packages/tokens/tokens.json teacherAccents (keys, order and colours)', () => {
    const tokens = JSON.parse(readFileSync(TOKENS, 'utf8')) as { teacherAccents: Record<string, { color: string }> };
    expect(Object.keys(tokens.teacherAccents)).toEqual([...ACCENTS]);
    for (const k of ACCENTS) expect(ACCENT_HEX[k]).toBe(tokens.teacherAccents[k].color);
  });
});
