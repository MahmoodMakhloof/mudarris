import { SLUG_RE } from '@/lib/slug';

// DEMO_SLUG is a runtime env of the container (docker-compose passes it at `up`, not at build). The static home
// page cannot read it, so its demo button fetches it here; changing DEMO_SLUG then needs a restart, not a rebuild.
export const dynamic = 'force-dynamic';

export function demoSlug(raw: string | undefined): string | null {
  const s = raw?.trim().toLowerCase() ?? '';
  return SLUG_RE.test(s) ? s : null;
}

export function GET(): Response {
  return Response.json({ slug: demoSlug(process.env.DEMO_SLUG) }, { headers: { 'cache-control': 'public, max-age=60' } });
}
