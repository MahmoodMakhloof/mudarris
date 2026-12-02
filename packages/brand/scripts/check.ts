// Regenerates every output in memory and compares it byte-for-byte with the
// committed file (preflight C4: SVGs are compared exactly; PNGs and the ICO by
// dimensions, manifest by its path/size keys; sha256 of binaries only with --strict).
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { OWNED_DIRS, outputs, rasters } from './outputs';
import { docsAssets, staleDocsAssets } from './sync-docs';

const root = (p: string) => fileURLToPath(new URL(`../${p}`, import.meta.url));
const strict = process.argv.includes('--strict');
const expected = outputs();
const rast = rasters();
const bad: string[] = [];

for (const [rel, content] of Object.entries(expected)) {
  const path = root(rel);
  if (!existsSync(path)) bad.push(`missing: ${rel}`);
  else if (readFileSync(path, 'utf8') !== content) bad.push(`out of date: ${rel}`);
}

const dims = (b: Buffer) => `${b.readUInt32BE(16)}x${b.readUInt32BE(20)}`;
const keys = (m: string) =>
  JSON.stringify((JSON.parse(m).assets as { path: string; width?: number; height?: number }[]).map((a) => [a.path, a.width, a.height]));
for (const [rel, want] of Object.entries(rast)) {
  const path = root(rel);
  if (!existsSync(path)) { bad.push(`missing: ${rel}`); continue; }
  const have = readFileSync(path);
  if (rel.endsWith('.png')) {
    if (dims(have) !== dims(want as Buffer)) bad.push(`wrong dimensions: ${rel}`);
  } else if (rel.endsWith('.ico')) {
    if (!have.subarray(0, 6).equals((want as Buffer).subarray(0, 6))) bad.push(`out of date: ${rel}`);
  } else if (keys(have.toString('utf8')) !== keys(want as string)) bad.push(`manifest keys differ: ${rel}`);
  if (strict && !have.equals(Buffer.isBuffer(want) ? want : Buffer.from(want))) bad.push(`sha256 differs (--strict): ${rel}`);
}
for (const dir of OWNED_DIRS) {
  if (!existsSync(root(dir))) continue;
  for (const f of readdirSync(root(dir))) {
    if (!(`${dir}/${f}` in expected) && !(`${dir}/${f}` in rast)) bad.push(`unexpected: ${dir}/${f}`);
  }
}

// docs/brand/assets: byte-for-byte copies (tokens.css, fonts, SVGs).
for (const [rel, buf] of Object.entries(docsAssets())) {
  const path = fileURLToPath(new URL(`../../../docs/brand/${rel}`, import.meta.url));
  if (!existsSync(path)) bad.push(`missing: docs/brand/${rel}`);
  else if (!readFileSync(path).equals(buf)) bad.push(`out of date: docs/brand/${rel}`);
}
for (const rel of staleDocsAssets()) bad.push(`unexpected: docs/brand/${rel}`);

if (bad.length) {
  for (const b of bad) console.error(`brand: ${b}`);
  console.error('brand: run `pnpm -C packages/brand build`');
  process.exit(1);
}
console.log(`brand: up to date (${Object.keys(expected).length + Object.keys(rast).length} files)`);
