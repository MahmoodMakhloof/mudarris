// POST /web-api/revalidate: the editor calls this after a save, a slug change or a media change so the public page
// (`/<slug>`, cached 60 s and tagged `teacher:<slug>`, see lib/public-page.ts) shows the new content at once.
// The caller proves who they are with their access token; the slug to revalidate comes from the API (`GET /profile`),
// never from the request. After a rename the editor also sends `previous` (the old slug) so its cached redirect/page
// is dropped too; it is only used after the slug rule check AND the API confirms it now redirects to the caller's slug.
import 'server-only';
import { revalidatePath, revalidateTag } from 'next/cache';
import { NextResponse } from 'next/server';
import { apiBase } from '@/lib/api-server';
import { teacherTag } from '@/lib/public-page';
import { allow, allowIp } from '@/lib/revalidate-limit';
import { SLUG_RE } from '@/lib/slug';

export const dynamic = 'force-dynamic';

/** First `x-forwarded-for` entry (the proxy-appended client address), a coarse rate-limit key only. */
function ipOf(req: Request): string {
  return (req.headers.get('x-forwarded-for') ?? '').split(',')[0]!.trim().slice(0, 64) || 'unknown';
}

/**
 * True only when the API says `previous` is now an old slug that redirects to `slug` (the caller's verified slug),
 * i.e. it really was this teacher's. Any other answer or failure means: do not touch that cache entry.
 */
async function wasMine(previous: string, slug: string): Promise<boolean> {
  try {
    const r = await fetch(`${apiBase()}/public/t/${encodeURIComponent(previous)}`, {
      headers: { accept: 'application/json' },
      cache: 'no-store',
      signal: AbortSignal.timeout(10_000),
    });
    if (!r.ok) return false;
    const j = (await r.json().catch(() => null)) as { kind?: unknown; slug?: unknown } | null;
    return j?.kind === 'moved' && j.slug === slug;
  } catch {
    return false;
  }
}

const err = (status: number, code: string) => NextResponse.json({ error: { code } }, { status, headers: { 'cache-control': 'no-store' } });

export async function POST(req: Request): Promise<NextResponse> {
  const m = /^Bearer\s+(\S+)$/i.exec(req.headers.get('authorization') ?? '');
  if (!m) return err(401, 'unauthorized');
  const token = m[1]!;
  if (!allowIp(ipOf(req))) return err(429, 'rate_limited');

  let res: Response;
  try {
    res = await fetch(`${apiBase()}/profile`, {
      headers: { authorization: `Bearer ${token}`, accept: 'application/json' },
      cache: 'no-store',
      signal: AbortSignal.timeout(10_000),
    });
  } catch {
    return err(502, 'upstream_unavailable');
  }
  if (res.status === 401) return err(401, 'unauthorized');
  if (!res.ok) return err(502, 'upstream_error');
  const slug = ((await res.json().catch(() => null)) as { slug?: unknown } | null)?.slug;
  if (typeof slug !== 'string' || !SLUG_RE.test(slug)) return err(502, 'upstream_error');

  // Authenticated now: the per-user bucket is keyed on the verified slug, so forged tokens cannot mint fresh buckets.
  if (!allow(slug)) return err(429, 'rate_limited');

  const body = (await req.json().catch(() => null)) as { previous?: unknown } | null;
  const candidate = typeof body?.previous === 'string' && SLUG_RE.test(body.previous) && body.previous !== slug ? body.previous : null;
  const previous = candidate && (await wasMine(candidate, slug)) ? candidate : null;

  // `expire: 0`: the next request recomputes instead of serving the stale copy once (stale-while-revalidate).
  for (const s of previous ? [slug, previous] : [slug]) {
    revalidateTag(teacherTag(s), { expire: 0 });
    revalidatePath('/' + s);
  }
  return NextResponse.json({ revalidated: slug }, { headers: { 'cache-control': 'no-store' } });
}
