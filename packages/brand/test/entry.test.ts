// Final review I2: the root entry `@mudarris/brand` is pure (safe in client bundles and
// edge runtimes); HarfBuzz and node:fs live behind `@mudarris/brand/shape`.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { mapPairs, shapeToPaths } from '../src/server';

const pkg = new URL('../', import.meta.url);
const BANNED = /^(harfbuzzjs|@resvg\/resvg-js|node:fs|fs|node:child_process)$/;

/** Every bare specifier reachable from `entry` through relative imports (static graph). */
function bareImports(entry: URL): Set<string> {
  const seen = new Set<string>();
  const bare = new Set<string>();
  const walk = (file: URL) => {
    if (seen.has(file.href)) return;
    seen.add(file.href);
    const src = readFileSync(file, 'utf8');
    for (const m of src.matchAll(/^\s*(?:import|export)\b[^'"]*?from\s+['"]([^'"]+)['"]|^\s*import\s+['"]([^'"]+)['"]/gm)) {
      const spec = (m[1] ?? m[2])!;
      if (spec.startsWith('.')) walk(new URL(`${spec}.ts`, file));
      else bare.add(spec);
    }
  };
  walk(entry);
  return bare;
}

describe('package entry points', () => {
  const exp = JSON.parse(readFileSync(new URL('package.json', pkg), 'utf8')).exports;

  it('exports "." (pure) and "./shape" (server-only)', () => {
    expect(exp['.']).toBe('./src/index.ts');
    expect(exp['./shape']).toBe('./src/server.ts');
  });

  it('the "." module graph imports no fs and no WASM', () => {
    const bare = [...bareImports(new URL('src/index.ts', pkg))];
    expect(bare.filter((s) => BANNED.test(s))).toEqual([]);
  });

  it('import("@mudarris/brand") succeeds when those modules cannot load', () => {
    const hooks = fileURLToPath(new URL('fixtures/block-hooks.mjs', import.meta.url));
    const out = execFileSync(
      process.execPath,
      ['--import', 'tsx', '--import', hooks, '--input-type=module', '-e',
        "const m = await import('@mudarris/brand'); console.log(JSON.stringify([typeof m.BRAND, typeof m.WORD_BOX, typeof m.MARK_D, 'shapeToPaths' in m]))"],
      { cwd: fileURLToPath(pkg), encoding: 'utf8' },
    );
    expect(JSON.parse(out.trim().split('\n').pop()!)).toEqual(['object', 'object', 'string', false]);
  });

  it('LAUNCHER_BACKGROUND is the brand green and is documented for the apps', async () => {
    const m = await import('../src/index');
    expect(m.LAUNCHER_BACKGROUND).toBe(m.BRAND.green);
    expect(readFileSync(new URL('README.md', pkg), 'utf8')).toContain(m.LAUNCHER_BACKGROUND);
  });

  it('the server entry exposes shaping and the builder', async () => {
    const m = await import('../src/server');
    for (const k of ['shapeToPaths', 'fontMetrics', 'buildSvgs']) expect(m, k).toHaveProperty(k);
  });
});

describe('shapeToPaths', () => {
  it('gives the same outlines for a font URL and for its bytes', () => {
    const url = new URL('../../mudarris_design/fonts/IBMPlexSansArabic-Bold.ttf', import.meta.url);
    const bytes = new Uint8Array(readFileSync(url));
    expect(shapeToPaths(bytes, 'مدرس', 100)).toEqual(shapeToPaths(url, 'مدرس', 100));
  });
});

describe('mapPairs', () => {
  const id = (x: number, y: number): [number, number] => [x, y];
  it('maps a well-formed path', () => expect(mapPairs('M0,0L10 5Z', id)).toBe('M0 0 L10 5 Z'));
  it('throws when the path has commands or text it does not understand', () => {
    expect(() => mapPairs('M0 0 A5 5 0 0 1 10 10', id)).toThrow(/mapPairs/);
    expect(() => mapPairs('M0 0 L10', id)).toThrow(/mapPairs/);
  });
});
