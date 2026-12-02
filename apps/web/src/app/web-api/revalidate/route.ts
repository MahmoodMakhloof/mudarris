// POST /web-api/revalidate: the editor calls this after a save, a slug change or a media change so the public page
// (`/<slug>`, cached 60 s and tagged `teacher:<slug>`, see lib/public-page.ts) shows the new content at once.
// The caller proves who they are with their access token; the slug to revalidate comes from the API (`GET /profile`),
// never from the request. After a rename the editor also sends `previous` (the old slug) so its cached redirect/page
// is dropped too; that value is only ever used as a cache key after the slug rule check.
import 'server-only';
import { revalidatePath, revalidateTag } from 'next/cache';
import { NextResponse } from 'next/server';
import { apiBase } from '@/lib/api-server';
import { teacherTag } from '@/lib/public-page';
import { allow } from '@/lib/revalidate-limit';
import { SLUG_RE } from '@/lib/slug';

export const dynamic = 'force-dynamic';

/** `sub` of the access token, unverified: only a rate-limit key. The API call below is what authenticates it. */
function subOf(token: string): string {
  try {
    const part = token.split('.')[1] ?? '';
    const p = JSON.parse(Buffer.from(part, 'base64url').toString('utf8')) as { sub?: unknown };
    return typeof p.sub === 'string' ? p.sub.slice(0, 64) : 'anon';
  } catch {
    return 'anon';
  }
}

const err = (status: number, code: string) => NextResponse.json({ error: { code } }, { status, headers: { 'cache-control': 'no-store' } });

export async function POST(req: Request): Promise<NextResponse> {
  const m = /^Bearer\s+(\S+)$/i.exec(req.headers.get('authorization') ?? '');
  if (!m) return err(401, 'unauthorized');
  const token = m[1]!;
  if (!allow(subOf(token))) return err(429, 'rate_limited');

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

  const body = (await req.json().catch(() => null)) as { previous?: unknown } | null;
  const previous = typeof body?.previous === 'string' && SLUG_RE.test(body.previous) && body.previous !== slug ? body.previous : null;

  // `expire: 0`: the next request recomputes instead of serving the stale copy once (stale-while-revalidate).
  for (const s of previous ? [slug, previous] : [slug]) {
    revalidateTag(teacherTag(s), { expire: 0 });
    revalidatePath('/' + s);
  }
  return NextResponse.json({ revalidated: slug }, { headers: { 'cache-control': 'no-store' } });
}
