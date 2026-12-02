import { buildIcons } from '../src/svg';

/** Every generated file, path relative to packages/brand -> content. */
export function outputs(): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [name, svg] of Object.entries(buildIcons())) out[`assets/svg/${name}`] = svg;
  return out;
}

/** Directories owned entirely by the generator: stray files there fail `check`. */
export const OWNED_DIRS = ['assets/svg'];
