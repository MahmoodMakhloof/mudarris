// Pure brand constants: colours and sizes. No I/O, so this module is safe in client bundles.

/** Mirrors `brand` in packages/tokens/tokens.json; a test keeps the two equal. */
export const BRAND = {
  ink: '#111917',
  paper: '#FFFFFF',
  green: '#0B7A5C',
  greenLight: '#8FE0C4',
} as const;

export const ARIA_LABEL = 'مدرّس';

/** Android adaptive icon canvas (dp). */
export const ADAPTIVE_CANVAS = 108;
/** Width of the mark on the adaptive canvas, inside the safe zone. */
export const ADAPTIVE_MARK_WIDTH = 50;

export const FAVICON = { size: 32, r: 7, markWidth: 24 } as const;

export type WordmarkColors = { letters: string; shadda: string };

/** `light` sits on light grounds, `dark` on dark or green ones. */
export const WORDMARK_COLORS = {
  light: { letters: BRAND.ink, shadda: BRAND.green },
  dark: { letters: BRAND.paper, shadda: BRAND.greenLight },
  mono: { letters: BRAND.ink, shadda: BRAND.ink },
} as const satisfies Record<string, WordmarkColors>;

/** Padding around the wordmark's ink, in its own units. */
export const WORDMARK_PADDING = 3;
/** Lockup: tile height against the word's height, and the gap between them. */
export const LOCKUP = { tile: 1.12, gap: 0.24 } as const;

/** Launcher, adaptive-icon and splash background (Android, iOS). */
export const LAUNCHER_BACKGROUND = BRAND.green;
