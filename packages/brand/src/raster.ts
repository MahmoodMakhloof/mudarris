// Raster exports rendered from the outlined SVGs with resvg (no system fonts,
// so output depends only on the input and the pinned resvg version).

import { createHash } from 'node:crypto';
import { deflateSync } from 'node:zlib';
import { Resvg } from '@resvg/resvg-js';
import { MARK_D } from './geometry';
import { round2, shapeToPaths, translatePath } from './shape';
import { BRAND, fitPath, LAUNCHER_BACKGROUND, svgDoc } from './svg';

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

/** Play Store icon: full-bleed green (Play applies its own mask), the mark on top. */
export function playStoreSvg(): string {
  return svgDoc('0 0 100 100', [`<rect x="0" y="0" width="100" height="100" fill="${LAUNCHER_BACKGROUND}"/>`, `<path d="${MARK_D}" fill="${BRAND.paper}"/>`]);
}

const CRC_TABLE = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
function crc32(b: Buffer): number {
  let c = 0xffffffff;
  for (const x of b) c = CRC_TABLE[(c ^ x) & 255]! ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}
function chunk(type: string, data: Buffer): Buffer {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type, 'latin1'), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(td));
  return Buffer.concat([len, td, crc]);
}

/**
 * Encode straight RGBA pixels as an 8-bit truecolour PNG with NO alpha channel (colour
 * type 2), compositing every pixel over `bg`. App Store Connect rejects icons with alpha.
 */
export function encodePngRgb(rgba: Uint8Array, width: number, height: number, bg: [number, number, number]): Buffer {
  const stride = width * 3 + 1;
  const raw = Buffer.alloc(stride * height);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const i = (y * width + x) * 4;
      const a = rgba[i + 3]! / 255;
      for (let c = 0; c < 3; c++) raw[y * stride + 1 + x * 3 + c] = Math.round(rgba[i + c]! * a + bg[c]! * (1 - a));
    }
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 2; // colour type: truecolour, no alpha
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(raw, { level: 9 })),
    chunk('IEND', Buffer.alloc(0)),
  ]);
}

const hexRgb = (hex: string): [number, number, number] => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16)) as [number, number, number];

/** iOS App Store / launcher icon: the Play Store art (full-bleed green, white mark), opaque RGB. */
export function renderIos1024(): Buffer {
  const r = new Resvg(playStoreSvg(), { fitTo: { mode: 'width', value: 1024 }, font: { loadSystemFonts: false } }).render();
  return encodePngRgb(r.pixels, r.width, r.height, hexRgb(LAUNCHER_BACKGROUND));
}

/** Android notification small icon sizes (24 dp) per density bucket. */
export const NOTIFICATION_SIZES = { mdpi: 24, hdpi: 36, xhdpi: 48, xxhdpi: 72, xxxhdpi: 96 } as const;

/**
 * Notification small icon: the mark alone, solid white on transparent (Android tints it and
 * uses only the alpha). 24-unit canvas with the 2-unit keyline padding: the mark is 20 wide.
 */
export function notificationSvg(): string {
  return svgDoc('0 0 24 24', [`<path d="${fitPath(MARK_D, 20, 12, 12)}" fill="#FFFFFF"/>`]);
}

const OG_TAGLINE = 'الحضور والحسابات والامتحانات ومتابعة ولي الأمر';
const OG_FONT = new URL('../../mudarris_design/fonts/IBMPlexSansArabic-SemiBold.ttf', import.meta.url);

/** Default Open Graph card: the white word on the brand green, and under it one line on what the product does. */
export function ogSvg(wordmarkDark: string): string {
  const vb = /viewBox="([^"]+)"/.exec(wordmarkDark)![1]!;
  const [, , w, h] = vb.split(' ').map(Number) as [number, number, number, number];
  const inner = wordmarkDark.split('\n').slice(1, -2).join('\n'); // drop <svg>, </svg> and the trailing ''
  const width = 480;
  const line = shapeToPaths(OG_FONT, OG_TAGLINE, 44);
  const lineD = translatePath(line.glyphs.map((g) => g.d).filter(Boolean).join(' '), round2((1200 - line.advance) / 2), 500);
  const height = (width * h) / w;
  return svgDoc('0 0 1200 630', [
    `<rect x="0" y="0" width="1200" height="630" fill="${LAUNCHER_BACKGROUND}"/>`,
    `<svg x="${(1200 - width) / 2}" y="${(255 - height / 2).toFixed(2)}" width="${width}" height="${height.toFixed(2)}" viewBox="${vb}">`,
    inner,
    '</svg>',
    `<path d="${lineD}" fill="${BRAND.paper}"/>`,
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
  out['assets/png/ios-1024.png'] = renderIos1024();
  const note = notificationSvg();
  for (const [d, s] of Object.entries(NOTIFICATION_SIZES)) out[`assets/png/ic_stat_mudarris-${d}.png`] = renderPng(note, { width: s });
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
