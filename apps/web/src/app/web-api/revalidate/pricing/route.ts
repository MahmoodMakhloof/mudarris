// POST /web-api/revalidate/pricing: the admin's plans page calls this after a save, so the pricing page (its API answer
// is kept 5 minutes, see lib/site-pricing.ts) shows the new plans at once. The caller proves who they are with their
// admin access token, which the API checks; a teacher's token is refused there.
import 'server-only';
import { revalidateTag } from 'next/cache';
import { NextResponse } from 'next/server';
import { apiBase } from '@/lib/api-server';
import { allowIp } from '@/lib/revalidate-limit';
import { PRICING_TAG } from '@/lib/site-pricing';

export const dynamic = 'force-dynamic';

const err = (status: number, code: string) => NextResponse.json({ error: { code } }, { status, headers: { 'cache-control': 'no-store' } });

export async function POST(req: Request): Promise<NextResponse> {
  const m = /^Bearer\s+(\S+)$/i.exec(req.headers.get('authorization') ?? '');
  if (!m) return err(401, 'unauthorized');
  // First `x-forwarded-for` entry (the proxy-appended client address), a coarse rate-limit key only.
  if (!allowIp((req.headers.get('x-forwarded-for') ?? '').split(',')[0]!.trim().slice(0, 64) || 'unknown')) return err(429, 'rate_limited');
  let res: Response;
  try {
    res = await fetch(`${apiBase()}/admin/billing/settings`, {
      headers: { authorization: `Bearer ${m[1]!}`, accept: 'application/json' },
      cache: 'no-store',
      signal: AbortSignal.timeout(10_000),
    });
  } catch {
    return err(502, 'upstream_unavailable');
  }
  if (res.status === 401) return err(401, 'unauthorized');
  if (!res.ok) return err(502, 'upstream_error');
  // `expire: 0`: the next visitor gets the new page, not the old one once more (stale-while-revalidate).
  revalidateTag(PRICING_TAG, { expire: 0 });
  return NextResponse.json({ revalidated: PRICING_TAG }, { headers: { 'cache-control': 'no-store' } });
}
