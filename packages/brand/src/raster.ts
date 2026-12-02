// Raster exports rendered from the outlined SVGs with resvg (no system fonts,
// so output depends only on the input and the pinned resvg version).

import { createHash } from 'node:crypto';
import { Resvg } from '@resvg/resvg-js';
import { champGradient, ICON_COLORS, onyxGradient, shaddaOutline, svgDoc } from './svg';

export type Size = { width: number; height?: number };

export function renderPng(svg: string, size: Size): Buffer {
  const r = new Resvg(svg, { fitTo: { mode: 'width', value: size.width }, font: { loadSystemFonts: false } });
  return Buffer.from(r.render().asPng());
}

/** ICO container whose images are PNG payloads (width/height byte 0 means 256). */
export function writeIco(pngs: Buffer[]): Buffer {
  const head = Buffer.alloc(6 + 16 * pngs.length);
  head.writeUInt16LE(1, 2);
  head.writeUInt16LE(pngs.length, 4);
  let offset = head.length;
  pngs.forEach((png, i) => {
    const w = png.readUInt32BE(16);
    const h = png.readUInt32BE(20);
    const e = 6 + 16 * i;
    head[e] = w >= 256 ? 0 : w;
    head[e + 1] = h >= 256 ? 0 : h;
    head.writeUInt16LE(1, e + 4); // colour planes
    head.writeUInt16LE(32, e + 6); // bits per pixel
    head.writeUInt32LE(png.length, e + 8);
    head.writeUInt32LE(offset, e + 12);
    offset += png.length;
  });
  return Buffer.concat([head, ...pngs]);
}

/** Play Store icon: full-bleed onyx (Play applies its own mask), shadda on top. */
export function playStoreSvg(): string {
  return svgDoc(
    '0 0 100 100',
    [`<rect x="0" y="0" width="100" height="100" fill="url(#mdr-onyx)"/>`, `<path d="${shaddaOutline()}" fill="url(#mdr-champ)"/>`],
    [champGradient(), onyxGradient()],
  );
}

/** Default Open Graph card: onyx with the centred dark wordmark. */
export function ogSvg(wordmarkDark: string): string {
  const vb = /viewBox="([^"]+)"/.exec(wordmarkDark)![1]!;
  const [, , w, h] = vb.split(' ').map(Number) as [number, number, number, number];
  const inner = wordmarkDark.split('\n').slice(2, -2).join('\n'); // drop <svg>, note, </svg>, trailing ''
  const width = 640;
  const height = (width * h) / w;
  return svgDoc('0 0 1200 630', [
    `<rect x="0" y="0" width="1200" height="630" fill="${ICON_COLORS.onyx}"/>`,
    `<svg x="${(1200 - width) / 2}" y="${((630 - height) / 2).toFixed(2)}" width="${width}" height="${height.toFixed(2)}" viewBox="${vb}">`,
    inner,
    '</svg>',
  ]);
}

const sha = (b: Buffer | string) => createHash('sha256').update(b).digest('hex');

/** Raster outputs (path relative to packages/brand -> bytes), plus the manifest. */
export function rasterOutputs(svgs: Record<string, string>): Record<string, Buffer | string> {
  const icon = svgs['assets/svg/icon.svg']!;
  const fav = svgs['assets/svg/favicon.svg']!;
  const out: Record<string, Buffer> = {};
  for (const s of [1024, 512, 192, 180, 48, 32, 16])
    out[`assets/png/icon-${s}.png`] = renderPng(s <= 32 ? fav : icon, { width: s });
  out['assets/png/play-store-512.png'] = renderPng(playStoreSvg(), { width: 512 });
  for (const k of ['foreground', 'background', 'monochrome'])
    out[`assets/png/adaptive-${k}-432.png`] = renderPng(svgs[`assets/svg/adaptive-${k}.svg`]!, { width: 432 });
  out['assets/png/og-default-1200x630.png'] = renderPng(ogSvg(svgs['assets/svg/wordmark-dark.svg']!), { width: 1200 });
  out['assets/favicon.ico'] = writeIco([16, 32, 48].map((s) => out[`assets/png/icon-${s}.png`]!));

  const entries = [
    ...Object.entries(svgs).map(([p, c]) => [p, Buffer.from(c)] as const),
    ...Object.entries(out),
  ].map(([p, b]) => {
    const e: { path: string; bytes: number; sha256: string; width?: number; height?: number } = {
      path: p.replace(/^assets\//, ''),
      bytes: b.length,
      sha256: sha(b),
    };
    if (p.endsWith('.png')) {
      e.width = b.readUInt32BE(16);
      e.height = b.readUInt32BE(20);
    }
    return e;
  });
  entries.sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
  return { ...out, 'assets/manifest.json': JSON.stringify({ assets: entries }, null, 2) + '\n' };
}
