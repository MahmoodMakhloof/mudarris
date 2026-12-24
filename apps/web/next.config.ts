import path from 'node:path';
import type { NextConfig } from 'next';
import { securityHeaders } from './src/lib/security-headers';

const repoRoot = path.join(__dirname, '../..');

const nextConfig: NextConfig = {
  output: 'standalone',
  outputFileTracingRoot: repoRoot,
  turbopack: { root: repoRoot },
  poweredByHeader: false,
  reactStrictMode: true,
  // Workspace packages ship TypeScript source (preflight C10).
  transpilePackages: ['@mudarris/tokens', '@mudarris/brand'],
  // Native / WASM (top-level await, ESM-only) modules stay external: @mudarris/brand/shape is server-only.
  serverExternalPackages: ['@resvg/resvg-js', 'harfbuzzjs'],
  // The OG route (Task 12) shapes text with @mudarris/brand/shape: trace its fonts and HarfBuzz WASM
  // (brand README, adjusted for the pnpm layout and preflight C11's font folder).
  outputFileTracingIncludes: {
    '/og/**': [
      '../../packages/mudarris_design/fonts/*.ttf',
      '../../node_modules/.pnpm/harfbuzzjs@*/node_modules/harfbuzzjs/dist/*.wasm',
    ],
  },
  async headers() {
    return securityHeaders().map(({ source, headers }) => ({ source, headers }));
  },
  async redirects() {
    return [
      // The link teachers share (`PUBLIC_BASE_URL/join?ref=…`, API referral.service.ts). The query is carried over;
      // the sign-up sends `ref` to the API, which ignores a code it does not know.
      { source: '/join', destination: '/signup', permanent: false },
      // The QR on a student's card, scanned with the phone's own camera: /p#<code>. The browser carries the fragment over.
      { source: '/p', destination: '/parent', permanent: false },
    ];
  },
  async rewrites() {
    // Dev and e2e only: in production Caddy owns /api and strips the prefix.
    if (process.env.DEV_API_PROXY !== '1') return [];
    const api = (process.env.API_INTERNAL_URL ?? 'http://127.0.0.1:3000').replace(/\/+$/, '');
    return [{ source: '/api/:path*', destination: `${api}/:path*` }];
  },
};

export default nextConfig;
