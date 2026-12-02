// Regenerates every output in memory and compares it byte-for-byte with the
// committed file (preflight C4: SVGs are compared exactly).
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { OWNED_DIRS, outputs } from './outputs';

const root = (p: string) => fileURLToPath(new URL(`../${p}`, import.meta.url));
const expected = outputs();
const bad: string[] = [];

for (const [rel, content] of Object.entries(expected)) {
  const path = root(rel);
  if (!existsSync(path)) bad.push(`missing: ${rel}`);
  else if (readFileSync(path, 'utf8') !== content) bad.push(`out of date: ${rel}`);
}
for (const dir of OWNED_DIRS) {
  if (!existsSync(root(dir))) continue;
  for (const f of readdirSync(root(dir))) {
    if (!(`${dir}/${f}` in expected)) bad.push(`unexpected: ${dir}/${f}`);
  }
}

if (bad.length) {
  for (const b of bad) console.error(`brand: ${b}`);
  console.error('brand: run `pnpm -C packages/brand build`');
  process.exit(1);
}
console.log(`brand: up to date (${Object.keys(expected).length} files)`);
