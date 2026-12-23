/**
 * Teacher page accents. Keys, order and colours mirror `teacherAccents` in packages/tokens/tokens.json
 * (Phase 0); accents.spec.ts checks them. The accent CHECK (migration 0039) lists the same keys.
 */
export const ACCENTS = ['green', 'blue', 'cyan', 'violet', 'pink', 'orange', 'brown', 'navy', 'slate'] as const;
export type Accent = (typeof ACCENTS)[number];

export const ACCENT_HEX: Readonly<Record<Accent, string>> = {
  green: '#0B7A5C',
  blue: '#255FCF',
  cyan: '#097995',
  violet: '#6F49C6',
  pink: '#BC2C74',
  orange: '#BF540C',
  brown: '#805A32',
  navy: '#1F3D69',
  slate: '#4A5E69',
};
