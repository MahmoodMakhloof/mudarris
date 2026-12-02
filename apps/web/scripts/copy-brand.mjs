// Copies the Phase 0 brand assets (@mudarris/brand/assets, committed outputs) into public/.
// Runs as prebuild/predev; the copies are gitignored.
import { copyFileSync, mkdirSync, readdirSync, rmSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const web = join(dirname(fileURLToPath(import.meta.url)), '..');
const assets = join(web, '../../packages/brand/assets');
const pub = join(web, 'public');

const files = [
  ['favicon.ico', 'favicon.ico'],
  ['svg/favicon.svg', 'favicon.svg'],
  ['png/icon-180.png', 'icon-180.png'],
  ['png/icon-192.png', 'icon-192.png'],
  ['png/icon-512.png', 'icon-512.png'],
  ['png/og-default-1200x630.png', 'og-default-1200x630.png'],
];

mkdirSync(pub, { recursive: true });
for (const [from, to] of files) copyFileSync(join(assets, from), join(pub, to));

const brandDir = join(pub, 'brand');
rmSync(brandDir, { recursive: true, force: true });
mkdirSync(brandDir, { recursive: true });
const svgs = readdirSync(join(assets, 'svg')).filter((f) => f.endsWith('.svg'));
for (const f of svgs) copyFileSync(join(assets, 'svg', f), join(brandDir, f));

console.log(`copy-brand: ${files.length} icons + ${svgs.length} brand SVGs -> public/`);
