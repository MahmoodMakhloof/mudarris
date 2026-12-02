import { readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { describe, expect, it } from 'vitest';

const SRC = join(__dirname, '../src');
const HEX = /#[0-9a-fA-F]{3,8}\b/;
// *.generated.ts is written by scripts/copy-brand.mjs from the packages/brand SVGs (hex fills, pinned by brand's own
// colour tests; preflight C14). Hand-written source stays hex-free.
const isGenerated = (name: string) => name.endsWith('.generated.ts');

function files(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
    const p = join(dir, e.name);
    if (e.isDirectory()) return files(p);
    return /\.(ts|tsx|css)$/.test(e.name) && !isGenerated(e.name) ? [p] : [];
  });
}

describe('no raw hex colours in src', () => {
  it('scans some files', () => {
    expect(files(SRC).length).toBeGreaterThan(0);
  });

  it('no #rgb / #rrggbb / #rrggbbaa literal anywhere under src (tokens only)', () => {
    const hits: string[] = [];
    for (const f of files(SRC)) {
      readFileSync(f, 'utf8').split('\n').forEach((line, i) => {
        if (HEX.test(line)) hits.push(`${relative(SRC, f)}:${i + 1}: ${line.trim()}`);
      });
    }
    expect(hits).toEqual([]);
  });
});
