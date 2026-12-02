export type SniffedType = 'image/png' | 'image/jpeg' | 'image/webp';
export interface SniffedImage {
  type: SniffedType;
  width: number;
  height: number;
}

/**
 * Identifies PNG, JPEG and WebP by magic bytes and reads the pixel size from the header. Anything
 * else (SVG, HTML, GIF, truncated data) is null: uploads are never trusted by their Content-Type.
 */
export function sniffImage(buf: Buffer): SniffedImage | null {
  const r = png(buf) ?? jpeg(buf) ?? webp(buf);
  return r && r.width > 0 && r.height > 0 ? r : null;
}

const PNG_SIG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

function png(b: Buffer): SniffedImage | null {
  if (b.length < 24 || !b.subarray(0, 8).equals(PNG_SIG) || b.toString('latin1', 12, 16) !== 'IHDR') return null;
  return { type: 'image/png', width: b.readUInt32BE(16), height: b.readUInt32BE(20) };
}

function jpeg(b: Buffer): SniffedImage | null {
  if (b.length < 4 || b[0] !== 0xff || b[1] !== 0xd8 || b[2] !== 0xff) return null;
  let i = 2;
  while (i + 1 < b.length) {
    if (b[i] !== 0xff) return null;
    let m = b[i + 1];
    // Fill bytes: any number of 0xFF before the marker code.
    while (m === 0xff && i + 2 < b.length) {
      i++;
      m = b[i + 1];
    }
    if (m === 0xff) return null;
    i += 2; // past FF <marker>
    if (m === 0x01 || (m >= 0xd0 && m <= 0xd7)) continue; // standalone markers, no length
    if (m === 0xd8 || m === 0xd9 || m === 0xda) return null; // SOI again, EOI, or scan data before any frame header
    if (i + 2 > b.length) return null;
    const len = b.readUInt16BE(i);
    if (len < 2) return null;
    // SOF0-SOF15 except DHT (C4), JPG (C8) and DAC (CC): precision(1) height(2) width(2).
    if (m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc) {
      if (i + 7 > b.length) return null;
      return { type: 'image/jpeg', height: b.readUInt16BE(i + 3), width: b.readUInt16BE(i + 5) };
    }
    i += len;
  }
  return null;
}

function webp(b: Buffer): SniffedImage | null {
  if (b.length < 16 || b.toString('latin1', 0, 4) !== 'RIFF' || b.toString('latin1', 8, 12) !== 'WEBP') return null;
  const fourcc = b.toString('latin1', 12, 16);
  if (fourcc === 'VP8X') {
    if (b.length < 30) return null;
    return { type: 'image/webp', width: b.readUIntLE(24, 3) + 1, height: b.readUIntLE(27, 3) + 1 };
  }
  if (fourcc === 'VP8 ') {
    // frame tag (3 bytes) then the key-frame start code 9D 01 2A, then 14-bit width and height.
    if (b.length < 30 || b[23] !== 0x9d || b[24] !== 0x01 || b[25] !== 0x2a) return null;
    return { type: 'image/webp', width: b.readUInt16LE(26) & 0x3fff, height: b.readUInt16LE(28) & 0x3fff };
  }
  if (fourcc === 'VP8L') {
    if (b.length < 25 || b[20] !== 0x2f) return null;
    const bits = b.readUInt32LE(21);
    return { type: 'image/webp', width: (bits & 0x3fff) + 1, height: ((bits >>> 14) & 0x3fff) + 1 };
  }
  return null;
}
