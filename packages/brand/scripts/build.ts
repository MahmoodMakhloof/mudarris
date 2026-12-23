import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DART_FILE, logoDart } from './dart';
import { outputs, rasters } from './outputs';

const root = (p: string) => fileURLToPath(new URL(`../${p}`, import.meta.url));

for (const [rel, content] of Object.entries(outputs())) {
  const path = root(rel);
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, content);
}
const r = rasters();
for (const rel of Object.keys(r)) mkdirSync(dirname(root(rel)), { recursive: true });
for (const [rel, content] of Object.entries(r)) writeFileSync(root(rel), content);
writeFileSync(root(DART_FILE), logoDart());
console.log(`brand: wrote ${Object.keys(outputs()).length + Object.keys(r).length} files`);
