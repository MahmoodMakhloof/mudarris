import { mkdirSync, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { emitCss } from './emit-css';
import { emitDart, shaddaPathFromSvg } from './emit-dart';
import { emitTs } from './emit-ts';

const root = (p: string) => fileURLToPath(new URL(`../${p}`, import.meta.url));
const tokens = JSON.parse(readFileSync(root('tokens.json'), 'utf8'));

// Preflight C5: the brand shadda is read only when the brand asset exists, so
// emitDart stays a pure function in tests and tokens never needs a brand build.
const shaddaSvg = root('../brand/assets/svg/shadda-gold.svg');
const shaddaPath = existsSync(shaddaSvg) ? shaddaPathFromSvg(readFileSync(shaddaSvg, 'utf8')) : undefined;

const outputs: Record<string, string> = {
  'dist/tokens.css': emitCss(tokens),
  'dist/tokens.ts': emitTs(tokens),
  '../mudarris_design/lib/src/tokens.g.dart': emitDart(tokens, { shaddaPath }),
};

const check = process.argv.includes('--check');
let bad = false;
for (const [rel, content] of Object.entries(outputs)) {
  const path = root(rel);
  if (check) {
    if (!existsSync(path) || readFileSync(path, 'utf8') !== content) {
      console.error(`tokens: out of date: ${rel}`);
      bad = true;
    }
  } else {
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, content);
  }
}
if (check) {
  if (bad) process.exit(1);
  console.log('tokens: up to date');
}
