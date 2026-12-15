// Server-only API reads (RSC, route handlers). Talks to the API directly on the internal network.
import 'server-only';
import { parseApiResponse } from './api';

export { ApiError } from './api';

export function apiBase(): string {
  return (process.env.API_INTERNAL_URL ?? 'http://api:3000').replace(/\/+$/, '');
}

export async function serverGet<T>(path: string, init: { revalidate?: number; tags?: string[] } = {}): Promise<T> {
  const next: { revalidate?: number; tags?: string[] } = {};
  if (init.revalidate !== undefined) next.revalidate = init.revalidate;
  if (init.tags) next.tags = init.tags;
  const res = await fetch(`${apiBase()}${path}`, {
    headers: { accept: 'application/json' },
    ...(Object.keys(next).length ? { next } : { cache: 'no-store' as const }),
  });
  return parseApiResponse<T>(res);
}
