// Browser-side API client. Client-safe: no server-only imports here (serverGet lives in api-server.ts).
// Same-origin `/api` (Caddy strips the prefix in prod; next.config rewrites it in dev/e2e),
// same-origin cookies, and the CSRF marker header the API's CsrfGuard requires on state changes.

export class ApiError extends Error {
  readonly status: number;
  readonly code: string;

  constructor(status: number, code: string, message: string) {
    super(message);
    this.name = 'ApiError';
    this.status = status;
    this.code = code;
  }
}

export const CSRF_HEADER = 'x-mudarris-csrf';

/** Parses an API response: 204 -> undefined, `{error:{code,message}}` -> ApiError, else the JSON body. */
export async function parseApiResponse<T>(res: Response): Promise<T> {
  if (res.status === 204) return undefined as T;
  const text = await res.text();
  let body: unknown = undefined;
  if (text) {
    try {
      body = JSON.parse(text);
    } catch {
      body = undefined;
    }
  }
  if (!res.ok) {
    const err = (body as { error?: { code?: unknown; message?: unknown } } | undefined)?.error;
    const code = typeof err?.code === 'string' ? err.code : `http_${res.status}`;
    const message = typeof err?.message === 'string' ? err.message : res.statusText || code;
    throw new ApiError(res.status, code, message);
  }
  return body as T;
}

export async function clientFetch<T>(
  path: string,
  init: RequestInit & { accessToken?: string } = {},
): Promise<T> {
  const { accessToken, headers, ...rest } = init;
  const h = new Headers(headers);
  h.set(CSRF_HEADER, '1');
  if (accessToken) h.set('authorization', `Bearer ${accessToken}`);
  if (typeof rest.body === 'string' && !h.has('content-type')) h.set('content-type', 'application/json');
  if (!h.has('accept')) h.set('accept', 'application/json');
  // `/web-api/*` are this app's own route handlers (same origin, not proxied to the API).
  const url = path.startsWith('/web-api/') ? path : `/api${path}`;
  const res = await fetch(url, { ...rest, headers: h, credentials: 'same-origin' });
  return parseApiResponse<T>(res);
}
