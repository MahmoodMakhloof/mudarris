// `@mudarris/brand`: the PURE entry. Geometry, colours, wordmark layout constants and SVG
// string helpers only. It must never import node:fs, harfbuzzjs (WASM), polygon-clipping
// or resvg, so it is safe in client components and edge runtimes (test/entry.test.ts).
// Shaping, outlining and the SVG builders are server-only: `@mudarris/brand/shape`.
export * from './geometry';
export * from './palette';
export * from './svgdoc';
