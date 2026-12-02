import { OgGlyphError, ogCache } from '@/lib/og';
import { SLUG_RE, fetchPublicPage } from '@/lib/public-page';
import { OG_DEFAULT } from '@/lib/site';

// GET /og/<slug>: the teacher's share image. The only importer of @mudarris/brand/shape (via lib/og); Node runtime.
export const runtime = 'nodejs';

const CACHE = 'public, max-age=3600, stale-while-revalidate=86400';

// Relative Location: the public host is whatever Caddy fronts, never the internal one.
const redirect = (to: string) => new Response(null, { status: 302, headers: { location: to, 'cache-control': 'public, max-age=60' } });
const notFound = () => new Response('Not found', { status: 404, headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'public, max-age=60' } });

export async function GET(_req: Request, { params }: { params: Promise<{ slug: string }> }): Promise<Response> {
  const slug = (await params).slug;
  if (!SLUG_RE.test(slug)) return notFound();
  const res = await fetchPublicPage(slug);
  if (!res) return notFound();
  if (res.kind === 'moved') {
    // Built only from the API's slug, re-validated: never an open redirect.
    if (typeof res.slug !== 'string' || !SLUG_RE.test(res.slug) || res.slug === slug) return notFound();
    return redirect(`/og/${res.slug}`);
  }
  if (res.kind !== 'page') return notFound();
  let png: Buffer;
  try {
    png = await ogCache.get(res);
  } catch (e) {
    // A name the brand fonts cannot shape (emoji, a rare script, Latin/digits needing bidi): the generic brand image instead (preflight C11).
    if (e instanceof OgGlyphError) return redirect(OG_DEFAULT);
    throw e;
  }
  return new Response(new Uint8Array(png), {
    status: 200,
    headers: { 'content-type': 'image/png', 'content-length': String(png.length), 'cache-control': CACHE },
  });
}
