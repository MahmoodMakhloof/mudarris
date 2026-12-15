/**
 * Teacher page accents. Keys, order and colours mirror `teacherAccents` in packages/tokens/tokens.json
 * (Phase 0); accents.spec.ts checks them. The migration's accent CHECK lists the same keys.
 */
export const ACCENTS = ['champagne', 'sapphire', 'emerald', 'ruby', 'amethyst', 'teal', 'copper', 'graphite'] as const;
export type Accent = (typeof ACCENTS)[number];

export const ACCENT_HEX: Readonly<Record<Accent, string>> = {
  champagne: '#C9A45C',
  sapphire: '#2B4C8C',
  emerald: '#1F6B52',
  ruby: '#9E2B3A',
  amethyst: '#5B3F8C',
  teal: '#1D6F78',
  copper: '#A8613A',
  graphite: '#3A3A3F',
};
