import { createHash } from 'node:crypto';
import { Resvg } from '@resvg/resvg-js';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { ApiError } from '@/lib/api';
import { OgGlyphError, buildTeacherOgSvg, capOgText, createOgCache, renderTeacherOg } from '@/lib/og';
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

  it('draws the name in white on his colour, up to the right margin', async () => {
    // Name baseline y=372, right edge x=1116: scan the band above it for the light text colour.
    const light = (svg: string) => {
      const img = new Resvg(svg, { font: { loadSystemFonts: false } }).render();
      const px = img.pixels;
      let n = 0;
      let minX = Infinity;
      let maxX = -Infinity;
      for (let y = 290; y < 400; y++)
        for (let x = 84; x < 1130; x++) {
          const i = (y * img.width + x) * 4;
          if (px[i]! > 240 && px[i + 1]! > 240 && px[i + 2]! > 240) {
            n++;
            minX = Math.min(minX, x);
            maxX = Math.max(maxX, x);
          }
        }
      return { n, minX, maxX };
    };
    const withName = light(await buildTeacherOgSvg(pageFixture()));
    expect(withName.n).toBeGreaterThan(500);
    expect(withName.maxX).toBeGreaterThan(1090); // right-aligned at 1116
    expect(withName.maxX).toBeLessThanOrEqual(1117);
  });

  it('auto-shrinks a long name to fit the width', async () => {
    const svg = await buildTeacherOgSvg(pageFixture({ displayName: 'عبد الرحمن محمد عبد العزيز السيد الشناوي الكبير' }));
    const m = /data-name-size="([\d.]+)" data-name-width="([\d.]+)"/.exec(svg);
    expect(m).not.toBeNull();
    expect(Number(m![1])).toBeLessThan(116);
    expect(Number(m![1])).toBeGreaterThanOrEqual(52);
    expect(Number(m![2])).toBeLessThanOrEqual(1032);
  });

  it('lists his grades on one line, as many as fit', async () => {
    const boxes = async (gradesTaught: string[]) => (await buildTeacherOgSvg(pageFixture({ gradesTaught }))).match(/fill-opacity/g)?.length ?? 0;
    expect(await boxes([])).toBe(0);
    expect(await boxes(['1st_secondary', '3rd_secondary', 'nope'])).toBe(2);
    const many = await boxes(['1st_primary', '2nd_primary', '3rd_primary', '4th_primary', '5th_primary', '6th_primary', '1st_preparatory']);
    expect(many).toBeGreaterThan(2);
    expect(many).toBeLessThan(6);
  });

  it('carries no text nodes (all text is shaped to paths) and no teacher-controlled markup', async () => {
    const svg = await buildTeacherOgSvg(pageFixture({ displayName: '<سامي>&"' }));
    expect(svg).not.toContain('<text');
    expect(svg).not.toContain('<script');
  });

  it('colours come from @mudarris/tokens', async () => {
    const { tokens } = await import('@mudarris/tokens');
    const svg = await buildTeacherOgSvg(pageFixture());
    expect(svg).toContain(`height="630" fill="${tokens.teacherAccents.blue.color}"`);
    expect(svg).toContain(tokens.teacherAccents.blue.on);
  });
});

describe('OG bidi fallback (P5-OG I1)', () => {
  it('a Latin letter or a digit in the name, honorific or subjects falls back (the shaper does no bidi)', async () => {
    await expect(buildTeacherOgSvg(pageFixture({ displayName: 'Ahmed' }))).rejects.toBeInstanceOf(OgGlyphError); // «مستر Ahmed»
    await expect(buildTeacherOgSvg(pageFixture({ displayName: 'أحمد 2024' }))).rejects.toBeInstanceOf(OgGlyphError); // «مستر أحمد 2024»
    await expect(buildTeacherOgSvg(pageFixture({ subjects: ['Physics'] }))).rejects.toBeInstanceOf(OgGlyphError);
    await expect(buildTeacherOgSvg(pageFixture({ displayName: 'أحمد ٢٠٢٤' }))).rejects.toBeInstanceOf(OgGlyphError);
  });

  it('the route serves the default image for «مستر Ahmed» and «مستر أحمد 2024»', async () => {
    const { GET } = await import('@/app/og/[slug]/route');
    for (const displayName of ['Ahmed', 'أحمد 2024']) {
      serverGet.mockImplementation(async () => pageFixture({ displayName, updatedAt: `2026-11-30T10:00:0${displayName.length % 10}.000Z` }));
      const res = await GET(new Request('http://x/og/mr-sami'), { params: Promise.resolve({ slug: 'mr-sami' }) });
      expect(res.status).toBe(302);
      expect(res.headers.get('location')).toBe('/og-default-1200x630.png');
    }
  });
});

describe('OG input caps and cache (P5-OG I2)', () => {
  it('caps the name at 60 graphemes and the subjects at 3 / 60 chars, with «…»', () => {
    const c = capOgText({ name: 'ب'.repeat(500), subjects: ['أ', 'ب', 'ج', 'د', 'ه'] });
    expect(Array.from(new Intl.Segmenter('ar', { granularity: 'grapheme' }).segment(c.name))).toHaveLength(61);
    expect(c.name.endsWith('…')).toBe(true);
    expect(c.subjects).toBe('أ، ب، ج');
    const long = capOgText({ name: 'سامي', subjects: ['ف'.repeat(200)] });
    expect(long.name).toBe('سامي');
    expect(long.subjects).toHaveLength(61);
    expect(long.subjects.endsWith('…')).toBe(true);
  });

  it('a huge input renders in bounded time', async () => {
    const t0 = Date.now();
    const png = await renderTeacherOg(pageFixture({ displayName: 'سامي '.repeat(20_000), subjects: Array.from({ length: 5000 }, () => 'فيزياء'.repeat(50)) }));
    expect(ihdr(png)).toEqual({ w: 1200, h: 630 });
    expect(Date.now() - t0).toBeLessThan(3000);
  });

  it('a cache hit (same slug + updatedAt) skips rendering; a new updatedAt renders again; LRU-bounded', async () => {
    const render = vi.fn(async () => Buffer.from('png'));
    const cache = createOgCache(render, 2);
    const a = pageFixture();
    await cache.get(a);
    await cache.get({ ...a });
    expect(render).toHaveBeenCalledTimes(1);
    await cache.get({ ...a, updatedAt: '2026-12-01T00:00:00.000Z' });
    expect(render).toHaveBeenCalledTimes(2);
    await cache.get({ ...a, slug: 'b-b-b' });
    expect(cache.size()).toBe(2);
    await cache.get(a); // evicted (least recently used) -> renders again
    expect(render).toHaveBeenCalledTimes(4);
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
    serverGet.mockImplementation(async () => pageFixture({ displayName: '\u{1F600}', updatedAt: '2026-11-29T00:00:00.000Z' }));
    const res = await call('mr-sami');
    expect(res.status).toBe(302);
    expect(res.headers.get('location')).toBe('/og-default-1200x630.png');
  });
});
