// Client-side resize/re-encode of the logo and cover before upload (client only).
// The limits mirror MEDIA_RULES in apps/api/src/settings/profile-media.service.ts: keep in step.

export const MEDIA_RULES = {
  logo: { maxBytes: 524288, minSide: 128 },
  cover: { maxBytes: 1572864, minWidth: 960, minHeight: 320 },
} as const;

/** Largest picked file we will even try to decode (before any work). */
export const MAX_PICK_BYTES = 15 * 1024 * 1024;
export const PICK_TYPES = ['image/png', 'image/jpeg', 'image/webp'] as const;

const LOGO_BOX = { w: 512, h: 512 };
const COVER_BOX = { w: 1600, h: 600 };
const QUALITIES = [0.9, 0.8, 0.7] as const;

/** An image we refuse; `message` is the Arabic text to show. */
export class ImageRejected extends Error {}

const MSG = {
  type: 'الصورة لازم تكون PNG أو JPEG أو WebP',
  big: 'الملف كبير أوي، اختار صورة أصغر من 15 ميجا',
  decode: 'ما قدرناش نقرا الصورة دي، جرّب صورة تانية',
  logoSmall: 'اللوجو صغير، لازم يكون 128 بكسل على الأقل',
  coverSmall: 'الغلاف صغير، لازم يكون 960×320 بكسل على الأقل',
  heavy: 'الصورة تقيلة حتى بعد الضغط، جرّب صورة أبسط',
} as const;

/** Checks that run before decoding: type and size of the picked file. Returns an Arabic message, or null when fine. */
export function checkPickedFile(file: File): string | null {
  if (!(PICK_TYPES as readonly string[]).includes(file.type)) return MSG.type;
  if (file.size > MAX_PICK_BYTES) return MSG.big;
  return null;
}

function toBlob(canvas: HTMLCanvasElement, type: string, quality: number): Promise<Blob> {
  return new Promise((resolve, reject) => canvas.toBlob((b) => (b ? resolve(b) : reject(new ImageRejected(MSG.decode))), type, quality));
}

export async function resizeForUpload(file: File, kind: 'logo' | 'cover'): Promise<Blob> {
  const pre = checkPickedFile(file);
  if (pre) throw new ImageRejected(pre);
  let bitmap: ImageBitmap;
  try {
    bitmap = await createImageBitmap(file);
  } catch {
    throw new ImageRejected(MSG.decode);
  }
  try {
    const box = kind === 'logo' ? LOGO_BOX : COVER_BOX;
    // A cover narrower than 3:1 is centre-cropped to 3:1 (the page shows it in a 3:1 band).
    const sx = 0, sw = bitmap.width;
    let sy = 0, sh = bitmap.height;
    if (kind === 'cover' && sw < sh * 3) {
      sh = Math.floor(sw / 3);
      sy = Math.floor((bitmap.height - sh) / 2);
    }
    const scale = Math.min(1, box.w / sw, box.h / sh); // never upscale
    const w = Math.max(1, Math.round(sw * scale));
    const h = Math.max(1, Math.round(sh * scale));
    if (kind === 'logo' && Math.min(w, h) < MEDIA_RULES.logo.minSide) throw new ImageRejected(MSG.logoSmall);
    if (kind === 'cover' && (w < MEDIA_RULES.cover.minWidth || h < MEDIA_RULES.cover.minHeight)) throw new ImageRejected(MSG.coverSmall);

    const canvas = document.createElement('canvas');
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext('2d');
    if (!ctx) throw new ImageRejected(MSG.decode);
    ctx.imageSmoothingQuality = 'high';
    ctx.drawImage(bitmap, sx, sy, sw, sh, 0, 0, w, h);

    const max = MEDIA_RULES[kind].maxBytes;
    let type = 'image/webp';
    for (const q of QUALITIES) {
      let blob = await toBlob(canvas, type, q);
      if (type === 'image/webp' && blob.type !== 'image/webp') {
        // Safari answers PNG for webp: JPEG has no alpha, so paint white under the image first.
        type = 'image/jpeg';
        ctx.globalCompositeOperation = 'destination-over';
        ctx.fillStyle = 'white';
        ctx.fillRect(0, 0, w, h);
        blob = await toBlob(canvas, type, q);
      }
      if (blob.size <= max) return blob;
    }
    throw new ImageRejected(MSG.heavy);
  } finally {
    bitmap.close?.();
  }
}
