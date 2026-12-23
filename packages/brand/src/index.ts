// `@mudarris/brand`: the PURE entry (geometry, colours, SVG string helpers). It must never import node:fs, harfbuzzjs
// or resvg, so it is safe in client components and edge runtimes (test/entry.test.ts).
// Text shaping and the SVG builder are server-only: `@mudarris/brand/shape`.
export * from './geometry';
export * from './palette';
export * from './svgdoc';
