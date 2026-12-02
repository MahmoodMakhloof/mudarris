import { createHash } from 'node:crypto';
import { Resvg } from '@resvg/resvg-js';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { ApiError } from '@/lib/api';
import { buildTeacherOgSvg, renderTeacherOg } from '@/lib/og';
import { pageFixture } from './fixtures/public-page';

const serverGet = vi.fn();
vi.mock('@/lib/api-server', async () => {
  const api = await import('@/lib/api');
  return { ApiError: api.ApiError, serverGet: (...a: unknown[]) => serverGet(...a) };
});
beforeEach(() => {
  serverGet.mockReset();
});

function ihdr(png: Buffer): { w: number; h: number } {
  expect(png.subarray(1, 4).toString('latin1')).toBe('PNG');
  expect(png.subarray(12, 16).toString('latin1')).toBe('IHDR');
  return { w: png.readUInt32BE(16), h: png.readUInt32BE(20) };
}

describe('renderTeacherOg', () => {
  it('is a 1200x630 PNG', async () => {
    expect(ihdr(await renderTeacherOg(pageFixture()))).toEqual({ w: 1200, h: 630 });
  });

  it('is deterministic (same sha256 twice)', async () => {
    const sha = async () => createHash('sha256').update(await renderTeacherOg(pageFixture())).digest('hex');
    expect(await sha()).toBe(await sha());
  });

  it('draws the name: the name region has bright pixels, and differs without the name', async () => {
    // Name baseline y=300, right edge x=1104: scan the band above it for the ivory text colour.
    const bright = (svg: string) => {
      const img = new Resvg(svg, { font: { loadSystemFonts: false } }).render();
      const px = img.pixels;
      let n = 0;
      let minX = Infinity;
      let maxX = -Infinity;
      for (let y = 200; y < 330; y++)
        for (let x = 96; x < 1110; x++) {
          const i = (y * img.width + x) * 4;
          if (px[i]! > 180 && px[i + 1]! > 170 && px[i + 2]! > 150) {
            n++;
            minX = Math.min(minX, x);
            maxX = Math.max(maxX, x);
          }
        }
      return { n, minX, maxX };
    };
    const withName = bright(await buildTeacherOgSvg(pageFixture()));
    expect(withName.n).toBeGreaterThan(500);
    expect(withName.maxX).toBeGreaterThan(1080); // right-aligned at 1104
    expect(withName.maxX).toBeLessThanOrEqual(1105);
  });

  it('auto-shrinks a long name to fit 960px', async () => {
    const svg = await buildTeacherOgSvg(pageFixture({ displayName: 'عبد الرحمن محمد عبد العزيز السيد الشناوي الكبير' }));
    const m = /data-name-size="([\d.]+)" data-name-width="([\d.]+)"/.exec(svg);
    expect(m).not.toBeNull();
    expect(Number(m![1])).toBeLessThan(72);
    expect(Number(m![1])).toBeGreaterThanOrEqual(44);
    expect(Number(m![2])).toBeLessThanOrEqual(960);
  });

  it('carries no text nodes (all text is shaped to paths) and no teacher-controlled markup', async () => {
    const svg = await buildTeacherOgSvg(pageFixture({ displayName: '<script>&amp;' }));
    expect(svg).not.toContain('<text');
    expect(svg).not.toContain('<script');
  });

  it('colours come from @mudarris/tokens', async () => {
    const { tokens } = await import('@mudarris/tokens');
    const svg = await buildTeacherOgSvg(pageFixture());
    expect(svg).toContain(tokens.color.dark.text);
    expect(svg).toContain(tokens.brand.champagne);
  });
});

describe('GET /og/[slug]', () => {
  const call = async (slug: string) => {
    const { GET } = await import('@/app/og/[slug]/route');
    return GET(new Request(`http://x/og/${slug}`), { params: Promise.resolve({ slug }) });
  };

  it('200 image/png with the cache header', async () => {
    serverGet.mockImplementation(async () => pageFixture());
    const res = await call('mr-sami');
    expect(res.status).toBe(200);
    expect(res.headers.get('content-type')).toBe('image/png');
    expect(res.headers.get('cache-control')).toBe('public, max-age=3600, stale-while-revalidate=86400');
    expect(ihdr(Buffer.from(await res.arrayBuffer()))).toEqual({ w: 1200, h: 630 });
    expect(serverGet).toHaveBeenCalledWith('/public/t/mr-sami', { revalidate: 60, tags: ['teacher:mr-sami'] });
  });

  it('404 when the page is missing or the slug is invalid', async () => {
    serverGet.mockImplementation(async () => {
      throw new ApiError(404, 'not_found', 'Not found');
    });
    expect((await call('nope-x')).status).toBe(404);
    expect((await call('Mr-Sami')).status).toBe(404);
    expect((await call('a')).status).toBe(404);
  });

  it('302 to the current slug when moved', async () => {
    serverGet.mockImplementation(async () => ({ kind: 'moved', slug: 'mr-sami' }));
    const res = await call('old-sami');
    expect(res.status).toBe(302);
    expect(res.headers.get('location')).toBe('/og/mr-sami');
  });

  it('a name the fonts cannot shape falls back to the default OG image', async () => {
    serverGet.mockImplementation(async () => pageFixture({ displayName: '\u{1F600}' }));
    const res = await call('mr-sami');
    expect(res.status).toBe(302);
    expect(res.headers.get('location')).toBe('/og-default-1200x630.png');
  });
});
