// Copies the token CSS, the bundled TTFs and the brand SVGs next to the HTML
// component sheet, so docs/brand/components.html opens from disk with no network.
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = (p: string) => fileURLToPath(new URL(`../../../${p}`, import.meta.url));

/** Published path (relative to docs/brand) -> bytes. */
export function docsAssets(): Record<string, Buffer> {
  const out: Record<string, Buffer> = {};
  out['assets/tokens.css'] = readFileSync(repo('packages/tokens/dist/tokens.css'));
  const fonts = repo('packages/mudarris_design/fonts');
  for (const f of readdirSync(fonts).sort()) {
    if (f.endsWith('.ttf') || f.endsWith('-OFL.txt')) out[`assets/fonts/${f}`] = readFileSync(`${fonts}/${f}`);
  }
  const svg = repo('packages/brand/assets/svg');
  for (const f of readdirSync(svg).sort()) if (f.endsWith('.svg')) out[`assets/svg/${f}`] = readFileSync(`${svg}/${f}`);
  return out;
}

export function syncDocs(): number {
  const assets = docsAssets();
  for (const [rel, buf] of Object.entries(assets)) {
    const path = repo(`docs/brand/${rel}`);
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, buf);
  }
  return Object.keys(assets).length;
}

/** Files under docs/brand/assets that the sync does not own (stale copies). */
export function staleDocsAssets(): string[] {
  const owned = docsAssets();
  const stale: string[] = [];
  const walk = (dir: string, prefix: string) => {
    if (!existsSync(dir)) return;
    for (const e of readdirSync(dir, { withFileTypes: true })) {
      const rel = `${prefix}/${e.name}`;
      if (e.isDirectory()) walk(`${dir}/${e.name}`, rel);
      else if (!(rel in owned)) stale.push(rel);
    }
  };
  walk(repo('docs/brand/assets'), 'assets');
  return stale;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  console.log(`docs: synced ${syncDocs()} files into docs/brand/assets`);
}
