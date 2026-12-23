// `@mudarris/brand/shape`: the SERVER-ONLY entry (Node runtime). It loads HarfBuzz (WASM, top-level await) and
// node:fs. Give `shapeToPaths` a font path, a file: URL or the font bytes.
export * from './index';
export { fontMetrics, mapPairs, shapeToPaths, translatePath } from './shape';
export type { FontSource, Shaped, ShapedGlyph } from './shape';
export { buildSvgs } from './svg';
