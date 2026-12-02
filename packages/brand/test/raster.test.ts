import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { inflateSync } from 'node:zlib';
import { describe, expect, it } from 'vitest';
import { renderPng, writeIco } from '../src/raster';

const dir = new URL('../assets/', import.meta.url);
const read = (f: string) => readFileSync(new URL(f, dir));

/** Minimal PNG decoder: 8-bit RGBA, non-interlaced (what resvg writes). */
function decode(buf: Buffer) {
  const width = buf.readUInt32BE(16);
  const height = buf.readUInt32BE(20);
  expect([buf[24], buf[25], buf[28]]).toEqual([8, 6, 0]);
  const idat: Buffer[] = [];
  for (let o = 8; o < buf.length; ) {
    const len = buf.readUInt32BE(o);
    if (buf.toString('latin1', o + 4, o + 8) === 'IDAT') idat.push(buf.subarray(o + 8, o + 8 + len));
    o += 12 + len;
  }
  const raw = inflateSync(Buffer.concat(idat));
  const stride = width * 4;
  const px = Buffer.alloc(stride * height);
  for (let y = 0; y < height; y++) {
    const f = raw[y * (stride + 1)]!;
    for (let i = 0; i < stride; i++) {
      const x = raw[y * (stride + 1) + 1 + i]!;
      const a = i >= 4 ? px[y * stride + i - 4]! : 0;
      const b = y ? px[(y - 1) * stride + i]! : 0;
      const c = i >= 4 && y ? px[(y - 1) * stride + i - 4]! : 0;
      const p = a + b - c;
      const pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c);
      const paeth = pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
      const add = [0, a, b, (a + b) >> 1, paeth][f]!;
      px[y * stride + i] = (x + add) & 255;
    }
  }
  return { width, height, px };
}

const SIZES = [1024, 512, 192, 180, 48, 32, 16];

describe('png exports', () => {
  it.each(SIZES)('icon-%i.png has matching IHDR dimensions', (s) => {
    const d = decode(read(`png/icon-${s}.png`));
    expect([d.width, d.height]).toEqual([s, s]);
  });

  it.each([
    ['png/play-store-512.png', 512, 512],
    ['png/adaptive-foreground-432.png', 432, 432],
    ['png/adaptive-background-432.png', 432, 432],
    ['png/adaptive-monochrome-432.png', 432, 432],
    ['png/og-default-1200x630.png', 1200, 630],
  ])('%s is %ix%i', (f, w, h) => {
    const d = decode(read(f));
    expect([d.width, d.height]).toEqual([w, h]);
  });

  it('adaptive foreground content lies inside the centred 264x264 square', () => {
    const { width, height, px } = decode(read('png/adaptive-foreground-432.png'));
    let x0 = width, y0 = height, x1 = -1, y1 = -1;
    for (let y = 0; y < height; y++)
      for (let x = 0; x < width; x++)
        if (px[(y * width + x) * 4 + 3]! > 0) {
          x0 = Math.min(x0, x); x1 = Math.max(x1, x);
          y0 = Math.min(y0, y); y1 = Math.max(y1, y);
        }
    const lo = (432 - 264) / 2;
    expect(x1).toBeGreaterThan(0);
    expect(x0).toBeGreaterThanOrEqual(lo);
    expect(y0).toBeGreaterThanOrEqual(lo);
    expect(x1).toBeLessThan(lo + 264);
    expect(y1).toBeLessThan(lo + 264);
  });

  it('icon-16.png shows the mark (>= 20 pixels differ from the background)', () => {
    const { width, height, px } = decode(read('png/icon-16.png'));
    const lum = (i: number) => (0.2126 * px[i]! + 0.7152 * px[i + 1]! + 0.0722 * px[i + 2]!) / 255;
    // centre pixel is inside the tile, so the tile background is the reference
    const bg = lum(((height >> 1) * width + 1) * 4);
    let n = 0;
    for (let i = 0; i < width * height * 4; i += 4) if (px[i + 3]! > 128 && Math.abs(lum(i) - bg) > 0.3) n++;
    expect(n).toBeGreaterThanOrEqual(20);
  });

  it('play-store-512.png is full bleed (corner alpha 255)', () => {
    const { px } = decode(read('png/play-store-512.png'));
    expect(px[3]).toBe(255);
  });

  it('icon-512.png keeps transparent squircle corners', () => {
    const { px } = decode(read('png/icon-512.png'));
    expect(px[3]).toBe(0);
  });
});

describe('favicon.ico', () => {
  it('starts with an ICONDIR for 3 images and embeds the 16/32/48 PNGs', () => {
    const ico = read('favicon.ico');
    expect([...ico.subarray(0, 6)]).toEqual([0, 0, 1, 0, 3, 0]);
    const sizes = [0, 1, 2].map((i) => ico[6 + i * 16]);
    expect(sizes).toEqual([16, 32, 48]);
    const off = ico.readUInt32LE(6 + 12);
    expect([...ico.subarray(off, off + 4)]).toEqual([0x89, 0x50, 0x4e, 0x47]);
  });

  it('writeIco encodes width 256 as 0', () => {
    const png = renderPng('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><rect width="1" height="1"/></svg>', { width: 256 });
    const ico = writeIco([png]);
    expect(ico[6]).toBe(0);
    expect(ico.readUInt32LE(6 + 8)).toBe(png.length);
  });
});

describe('manifest.json', () => {
  const m = JSON.parse(read('manifest.json').toString('utf8')) as {
    assets: { path: string; bytes: number; sha256: string; width?: number; height?: number }[];
  };
  it('is sorted by path and lists every asset kind', () => {
    const paths = m.assets.map((a) => a.path);
    expect(paths).toEqual([...paths].sort());
    for (const p of ['favicon.ico', 'png/icon-1024.png', 'png/play-store-512.png', 'svg/icon.svg'])
      expect(paths).toContain(p);
  });
  it('sha256 and bytes match the files', () => {
    for (const a of m.assets) {
      const b = read(a.path);
      expect(b.length, a.path).toBe(a.bytes);
      expect(createHash('sha256').update(b).digest('hex'), a.path).toBe(a.sha256);
    }
  });
});
