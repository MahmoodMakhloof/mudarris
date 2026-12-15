import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

describe('logo-svgs.generated.ts', () => {
  it('uses only colours from the token palette', () => {
    const gen = readFileSync(join(__dirname, '../src/components/ui/logo-svgs.generated.ts'), 'utf8');
    const tokens = readFileSync(join(__dirname, '../../../packages/tokens/dist/tokens.css'), 'utf8').toUpperCase();
    const hexes = [...new Set(gen.match(/#[0-9A-Fa-f]{6}\b/g) ?? [])];
    expect(hexes.length).toBeGreaterThan(0);
    expect(hexes.filter((h) => !tokens.includes(h.toUpperCase()))).toEqual([]);
  });

  it('has the three variants, all stripped of their own a11y name', () => {
    const gen = readFileSync(join(__dirname, '../src/components/ui/logo-svgs.generated.ts'), 'utf8');
    for (const v of ['wordmark', 'icon', 'lockup']) expect(gen).toContain(`"${v}"`);
    expect(gen).not.toContain('role=\\"img\\"');
  });
});
