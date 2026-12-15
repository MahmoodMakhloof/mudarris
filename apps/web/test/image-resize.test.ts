import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// A fake canvas: records the drawn size and returns blobs whose size depends on quality (to test the retry ladder).
let canvasSize = { w: 0, h: 0 };
let encoders: Record<string, (q: number) => { type: string; size: number }> = {};
const requested: { type: string; q: number }[] = [];

function install(width: number, height: number) {
  vi.stubGlobal('createImageBitmap', vi.fn(async () => ({ width, height, close: vi.fn() })));
  vi.stubGlobal('document', {
    createElement: () => ({
      set width(v: number) { canvasSize.w = v; },
      get width() { return canvasSize.w; },
      set height(v: number) { canvasSize.h = v; },
      get height() { return canvasSize.h; },
      getContext: () => ({ drawImage: vi.fn(), fillRect: vi.fn(), imageSmoothingQuality: '', fillStyle: '' }),
      toBlob: (cb: (b: Blob | null) => void, type: string, q: number) => {
        requested.push({ type, q });
        const e = (encoders[type] ?? encoders['image/webp'])!(q);
        cb(new Blob([new Uint8Array(e.size)], { type: e.type }));
      },
    }),
  });
}

const { resizeForUpload, ImageRejected } = await import('@/lib/image-resize');
const file = () => new File([new Uint8Array(10)], 'a.png', { type: 'image/png' });

beforeEach(() => {
  canvasSize = { w: 0, h: 0 };
  requested.length = 0;
  encoders = { 'image/webp': () => ({ type: 'image/webp', size: 1000 }), 'image/jpeg': () => ({ type: 'image/jpeg', size: 1000 }) };
});
afterEach(() => vi.unstubAllGlobals());

describe('resizeForUpload', () => {
  it('a 2000x2000 logo is scaled to 512x512 and encoded as webp at 0.9', async () => {
    install(2000, 2000);
    const b = await resizeForUpload(file(), 'logo');
    expect(canvasSize).toEqual({ w: 512, h: 512 });
    expect(b.type).toBe('image/webp');
    expect(requested[0]).toEqual({ type: 'image/webp', q: 0.9 });
  });

  it('never upscales: a 300x200 logo keeps its size', async () => {
    install(300, 200);
    await resizeForUpload(file(), 'logo');
    expect(canvasSize).toEqual({ w: 300, h: 200 });
  });

  it('a 100x100 logo is rejected below the API minimum with an Arabic message', async () => {
    install(100, 100);
    await expect(resizeForUpload(file(), 'logo')).rejects.toThrow(/128/);
    await expect(resizeForUpload(file(), 'logo')).rejects.toBeInstanceOf(ImageRejected);
  });

  it('a 3000x1000 cover becomes 1600x533', async () => {
    install(3000, 1000);
    await resizeForUpload(file(), 'cover');
    expect(canvasSize).toEqual({ w: 1600, h: 533 });
  });

  it('a 1000x300 cover is rejected (under 960x320)', async () => {
    install(1000, 300);
    await expect(resizeForUpload(file(), 'cover')).rejects.toBeInstanceOf(ImageRejected);
  });

  it('a cover narrower than 3:1 is cropped to 3:1 (never taller)', async () => {
    install(1600, 1600);
    await resizeForUpload(file(), 'cover');
    expect(canvasSize).toEqual({ w: 1600, h: 533 });
  });

  it('falls back to jpeg when the browser answers png for webp (Safari)', async () => {
    install(1000, 1000);
    encoders['image/webp'] = () => ({ type: 'image/png', size: 5000 });
    const b = await resizeForUpload(file(), 'logo');
    expect(b.type).toBe('image/jpeg');
    expect(requested.map((r) => r.type)).toEqual(['image/webp', 'image/jpeg']);
    expect(requested[1]!.q).toBe(0.9);
  });

  it('retries at 0.8 then 0.7 until the blob is within the byte limit', async () => {
    install(1000, 1000);
    encoders['image/webp'] = (q) => ({ type: 'image/webp', size: q >= 0.9 ? 600_000 : q >= 0.8 ? 540_000 : 500_000 });
    const b = await resizeForUpload(file(), 'logo');
    expect(requested.map((r) => r.q)).toEqual([0.9, 0.8, 0.7]);
    expect(b.size).toBe(500_000);
  });

  it('rejects when even 0.7 is too big', async () => {
    install(1000, 1000);
    encoders['image/webp'] = () => ({ type: 'image/webp', size: 600_000 });
    await expect(resizeForUpload(file(), 'logo')).rejects.toBeInstanceOf(ImageRejected);
  });

  it('an undecodable file is rejected with an Arabic message', async () => {
    vi.stubGlobal('createImageBitmap', vi.fn(async () => { throw new Error('bad'); }));
    await expect(resizeForUpload(file(), 'logo')).rejects.toBeInstanceOf(ImageRejected);
  });
});
