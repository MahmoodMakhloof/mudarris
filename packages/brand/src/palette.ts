// Pure brand constants: colours, sizes and wordmark layout. No I/O, no WASM, so this module
// is safe in client bundles (it is part of the `@mudarris/brand` root entry).

/**
 * Brand colours used by the icons. They mirror `packages/tokens/tokens.json`
 * (`brand` and `gradient`), which the Global Constraints fix forever; a test
 * asserts the two stay equal. Kept local so `@mudarris/brand` does not import tokens.
 */
export const ICON_COLORS = {
  onyx: '#0A0A0B',
  ivory: '#FAF7F0',
  champagne: '#D9B46A',
  champagneStops: [
    ['#F6E7C1', 0],
    ['#D9B46A', 0.45],
    ['#A67C34', 1],
  ],
  onyxRadial: { cx: 0.3, cy: 0.2, r: 1, stops: [['#26262A', 0], ['#0A0A0B', 1]] },
} as const;

export const DESIGNER_NOTE = '<!-- v0: engineering master, designer may refine -->';
export const ARIA_LABEL = 'مدرّس';

/** Android adaptive icon canvas (dp). The safe zone is SAFE_ZONE of it. */
export const ADAPTIVE_CANVAS = 108;
/** The adaptive foreground shadda spans half the canvas, inside the safe zone. */
export const ADAPTIVE_MARK_WIDTH = ADAPTIVE_CANVAS / 2;

export const FAVICON = { size: 32, r: 7, markWidth: 0.7 } as const;

/**
 * Wordmark layout, in units of the Arabic font size (`size`).
 * v0: engineering master, designer may refine.
 */
export const WORDMARK = {
  /** Arabic font size in SVG user units. */
  size: 100,
  /** Shaped text: the shadda (U+0651) is NOT shaped; our golden mark replaces it. */
  text: 'مدرس',
  /** The cluster of the ر, which carries the shadda. */
  shaddaCluster: 2,
  /**
   * The shadda's 60-unit design box spans this fraction of the font size: 30 px at a
   * 62 px font in logo-c-colors.html (0.48).
   */
  shaddaBox: 0.48,
  /** WORDMARK_SHADDA_D is drawn in a 60×30 box. */
  shaddaBoxUnits: 60,
  /** Gap between the shadda's bottom edge and the ر's top, as a fraction of the font size. */
  shaddaLift: 0.06,
  tagline: 'MUDARRIS',
  /** Tagline font size as a fraction of the Arabic size. */
  taglineSize: 0.18,
  /** Tagline tracking, in em of the tagline size (CSS letter-spacing .32em). */
  taglineTracking: 0.32,
  /** Arabic ink bottom to tagline cap top, as a fraction of the Arabic size (mockup: 8 px gap). */
  taglineGap: 0.25,
  /** Padding around the ink bbox, per axis, as a fraction of that axis. */
  padding: 0.08,
  /** Lockup: icon height and icon-to-wordmark gap, as fractions of the font size (100 px icon at 62 px). */
  lockupIcon: 1.6,
  lockupGap: 0.4,
} as const;

export type WordmarkColors = { letters: string; shadda: string; tagline: string };

/** Wordmark colours; a test pins them to tokens.json. */
export const WORDMARK_COLORS = {
  dark: { letters: '#F3E9D2', shadda: 'url(#mdr-champ)', tagline: '#D9B46A' },
  light: { letters: '#0A0A0B', shadda: '#A67C34', tagline: '#8A6A2C' },
  mono: { letters: '#0A0A0B', shadda: '#0A0A0B', tagline: '#0A0A0B' },
  // Two spot colours only: the tagline takes the gold spot.
  print: { letters: '#0A0A0B', shadda: '#A67C34', tagline: '#A67C34' },
} as const satisfies Record<string, WordmarkColors>;

/** Launcher / adaptive-icon background colour (Android, iOS) for Phases 3 and 4. */
export const LAUNCHER_BACKGROUND = '#0A0A0B';
