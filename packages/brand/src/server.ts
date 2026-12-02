// `@mudarris/brand/shape`: the SERVER-ONLY entry (Node runtime). It loads HarfBuzz (WASM,
// top-level await), polygon-clipping and node:fs. Fonts are read lazily on first use from
// static `new URL('../fonts/<File>.ttf', import.meta.url)` references, or pass font bytes.
export * from './index';
export { outlineStroke, pathBBox } from './outline';
export { fontMetrics, mapPairs, shapeToPaths, translatePath } from './shape';
export type { FontSource, Shaped, ShapedGlyph } from './shape';
export { buildIcons, fitPath, hairlineRing, shaddaOutline } from './svg';
export { buildWordmarks, FONTS, wordmarkLayout } from './wordmark';
