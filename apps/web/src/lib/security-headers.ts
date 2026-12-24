// Security headers for every page (Global Constraints). Applied by next.config.ts `headers()`.
// Next applies every matching rule in order and a later rule overrides an earlier one for the
// same key, so the order is load-bearing: all -> Turnstile pages -> reset-password, parent -> dashboard/admin.

export type HeaderRule = { source: string; headers: { key: string; value: string }[] };

const TURNSTILE = 'https://challenges.cloudflare.com';

function csp(opts: { turnstile?: boolean } = {}): string {
  const t = opts.turnstile ? ` ${TURNSTILE}` : '';
  return [
    "default-src 'self'",
    `script-src 'self' 'unsafe-inline'${t}`,
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data: blob:",
    "font-src 'self'",
    "connect-src 'self'",
    opts.turnstile ? `frame-src${t}` : "frame-src 'none'",
    "object-src 'none'",
    "base-uri 'none'",
    "form-action 'self'",
    "frame-ancestors 'none'",
  ].join('; ');
}

export function securityHeaders(): HeaderRule[] {
  const turnstile = [{ key: 'Content-Security-Policy', value: csp({ turnstile: true }) }];
  const private_ = [
    { key: 'X-Robots-Tag', value: 'noindex, nofollow' },
    { key: 'Cache-Control', value: 'no-store' },
  ];
  // A secret rides in the fragment of these pages: never leak the page URL, never cache it, and never load a third-party
  // script there (baseline CSP restated so no earlier rule can widen it).
  const secret = [
    { key: 'Content-Security-Policy', value: csp() },
    { key: 'Referrer-Policy', value: 'no-referrer' },
    { key: 'Cache-Control', value: 'no-store' },
  ];
  return [
    {
      source: '/(.*)', // matches `/` too (`/:path*` does not under Next's strict matching)
      headers: [
        { key: 'Content-Security-Policy', value: csp() },
        { key: 'Referrer-Policy', value: 'strict-origin-when-cross-origin' },
        { key: 'X-Content-Type-Options', value: 'nosniff' },
        { key: 'Permissions-Policy', value: 'camera=(), microphone=(), geolocation=()' },
        { key: 'Strict-Transport-Security', value: 'max-age=31536000; includeSubDomains' },
      ],
    },
    { source: '/signup', headers: turnstile },
    { source: '/:slug/register', headers: turnstile },
    { source: '/reset-password', headers: secret },
    { source: '/parent', headers: secret },
    { source: '/dashboard/:path*', headers: private_ },
    { source: '/admin/:path*', headers: private_ },
  ];
}
