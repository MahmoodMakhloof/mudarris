import { NextResponse, type NextRequest } from 'next/server';
import { SLUG_RE } from '@/lib/slug';

/**
 * `/Mr-Sami[/…]` -> 308 `/mr-sami[/…]` before routing and ISR (Review Focus 3). The page repeats the check, but on a
 * case-insensitive filesystem the ISR cache of `/mr-sami` would otherwise answer `/Mr-Sami` with a 200.
 * Paths whose lowercase first segment is not a slug pass through (and 404 in the page).
 */
export function proxy(req: NextRequest): NextResponse {
  const { pathname, search } = req.nextUrl;
  const m = /^\/([^/]+)(\/.*)?$/.exec(pathname);
  if (m) {
    const seg = m[1]!;
    const lower = seg.toLowerCase();
    if (seg !== lower && SLUG_RE.test(lower)) {
      // The target is the relative path `/${lower}${rest}${search}`. Next's proxy adapter requires an absolute Location
      // (a relative one is a 500), so it is resolved against the request URL; for a same-host target the adapter then
      // rewrites it back to the relative form on the wire (web/adapter.js getRelativeURL). The e2e asserts that.
      return NextResponse.redirect(new URL(`/${lower}${m[2] ?? ''}${search}`, req.nextUrl), 308);
    }
  }
  return NextResponse.next();
}

// Only first segments containing an uppercase ASCII letter reach the proxy.
export const config = { matcher: ['/:seg([A-Za-z0-9-]*[A-Z][A-Za-z0-9-]*)', '/:seg([A-Za-z0-9-]*[A-Z][A-Za-z0-9-]*)/:rest*'] };
