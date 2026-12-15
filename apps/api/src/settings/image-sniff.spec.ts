import { sniffImage } from './image-sniff';

/** PNG: signature + IHDR (width/height big-endian at bytes 16-23), optionally padded. */
function pngHeader(width: number, height: number, totalBytes = 33): Buffer {
  const b = Buffer.alloc(Math.max(totalBytes, 33));
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]).copy(b, 0);
  b.writeUInt32BE(13, 8);
  b.write('IHDR', 12, 'latin1');
  b.writeUInt32BE(width, 16);
  b.writeUInt32BE(height, 20);
  b[24] = 8; // bit depth
  b[25] = 6; // RGBA
  return b;
}

/** Baseline JPEG: SOI, an APP0 segment, then SOF0 with height/width. */
function jpegHeader(width: number, height: number): Buffer {
  const app0 = Buffer.from([0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00]);
  const dht = Buffer.from([0xff, 0xc4, 0x00, 0x04, 0x00, 0x00]); // C4 is a Huffman table, not a frame header
  const sof = Buffer.alloc(19);
  sof.writeUInt16BE(0xffc0, 0);
  sof.writeUInt16BE(17, 2);
  sof[4] = 8;
  sof.writeUInt16BE(height, 5);
  sof.writeUInt16BE(width, 7);
  return Buffer.concat([Buffer.from([0xff, 0xd8]), app0, dht, sof]);
}

function riff(chunk: Buffer): Buffer {
  const head = Buffer.alloc(12);
  head.write('RIFF', 0, 'latin1');
  head.writeUInt32LE(4 + chunk.length, 4);
  head.write('WEBP', 8, 'latin1');
  return Buffer.concat([head, chunk]);
}

function webpVp8x(width: number, height: number): Buffer {
  const c = Buffer.alloc(18);
  c.write('VP8X', 0, 'latin1');
  c.writeUInt32LE(10, 4);
  c.writeUIntLE(width - 1, 12, 3);
  c.writeUIntLE(height - 1, 15, 3);
  return riff(c);
}

function webpVp8(width: number, height: number): Buffer {
  const c = Buffer.alloc(18);
  c.write('VP8 ', 0, 'latin1');
  c.writeUInt32LE(10, 4);
  Buffer.from([0x9d, 0x01, 0x2a]).copy(c, 11);
  c.writeUInt16LE(width, 14);
  c.writeUInt16LE(height, 16);
  return riff(c);
}

function webpVp8l(width: number, height: number): Buffer {
  const c = Buffer.alloc(13);
  c.write('VP8L', 0, 'latin1');
  c.writeUInt32LE(5, 4);
  c[8] = 0x2f;
  c.writeUInt32LE(((width - 1) & 0x3fff) | (((height - 1) & 0x3fff) << 14), 9);
  return riff(c);
}

describe('sniffImage', () => {
  it('reads a minimal 1x1 PNG', () => {
    expect(sniffImage(pngHeader(1, 1, 67))).toEqual({ type: 'image/png', width: 1, height: 1 });
  });

  it('reads a 200x100 baseline JPEG, skipping non-frame markers such as C4', () => {
    expect(sniffImage(jpegHeader(200, 100))).toEqual({ type: 'image/jpeg', width: 200, height: 100 });
  });

  it('reads VP8X, VP8 and VP8L WebP headers', () => {
    expect(sniffImage(webpVp8x(1200, 400))).toEqual({ type: 'image/webp', width: 1200, height: 400 });
    expect(sniffImage(webpVp8(300, 200))).toEqual({ type: 'image/webp', width: 300, height: 200 });
    expect(sniffImage(webpVp8l(256, 128))).toEqual({ type: 'image/webp', width: 256, height: 128 });
  });

  it('rejects SVG, GIF, HTML and truncated or empty buffers', () => {
    expect(sniffImage(Buffer.from('<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>'))).toBeNull();
    expect(sniffImage(Buffer.from('GIF89a\x01\x00\x01\x00\x00\x00\x00'))).toBeNull();
    expect(sniffImage(Buffer.from('<!doctype html><html></html>'))).toBeNull();
    expect(sniffImage(Buffer.alloc(0))).toBeNull();
    expect(sniffImage(pngHeader(1, 1).subarray(0, 20))).toBeNull();
    expect(sniffImage(jpegHeader(200, 100).subarray(0, 12))).toBeNull();
    expect(sniffImage(webpVp8x(10, 10).subarray(0, 20))).toBeNull();
  });

  it('rejects zero dimensions', () => {
    expect(sniffImage(pngHeader(0, 10))).toBeNull();
  });
});
