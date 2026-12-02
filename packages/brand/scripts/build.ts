import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { outputs } from './outputs';

const root = (p: string) => fileURLToPath(new URL(`../${p}`, import.meta.url));

for (const [rel, content] of Object.entries(outputs())) {
  const path = root(rel);
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, content);
}
console.log(`brand: wrote ${Object.keys(outputs()).length} files`);
