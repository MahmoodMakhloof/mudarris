import { rasterOutputs } from '../src/raster';
import { buildSvgs } from '../src/svg';

/** Every generated SVG, path relative to packages/brand -> content. */
export function outputs(): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [name, svg] of Object.entries(buildSvgs())) out[`assets/svg/${name}`] = svg;
  return out;
}

/** Rasters, favicon.ico and manifest.json (Buffer for binaries, string for the manifest). */
export function rasters(): Record<string, Buffer | string> {
  return rasterOutputs(outputs());
}

/** Directories owned entirely by the generator: stray files there fail `check`. */
export const OWNED_DIRS = ['assets/svg', 'assets/png'];
