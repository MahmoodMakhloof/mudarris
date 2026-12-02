// v0: engineering master, designer may refine.
// Hand-authored from docs/brand/logo-c-colors.html, option C, palette 1 (champagne on onyx).
// A designer may replace these constants; the outline -> export -> check pipeline stays the same.

/** The shadda mark centreline, in the 100×100 icon space. Stroked round-capped, round-joined. */
export const SHADDA_D = 'M27 58 C33 43,40 43,42 56 C44 43,52 43,54 56 C56 43,64 41,73 49';
export const SHADDA_STROKE = 7;

/** The icon tile: a rounded square in the 100×100 icon space. */
export const SQUIRCLE = { x: 2, y: 2, w: 96, h: 96, r: 24 } as const;

/** The champagne hairline drawn just inside the tile edge. */
export const HAIRLINE = { inset: 0.5, width: 1, opacity: 0.35 } as const;

/** The small shadda that sits over the wordmark, in a 60×30 space. Round caps. */
export const WORDMARK_SHADDA_D = 'M4 24 C10 8,16 8,18 22 C20 8,28 8,30 22 C32 8,40 6,56 14';
export const WORDMARK_SHADDA_STROKE = 5;

/** Android adaptive icon safe zone: the central 66 dp of the 108 dp canvas. */
export const SAFE_ZONE = 66 / 108;
