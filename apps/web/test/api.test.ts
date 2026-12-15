import { afterEach, describe, expect, it, vi } from 'vitest';
import { ApiError, clientFetch } from '../src/lib/api';

function respond(status: number, body?: unknown) {
  const fetchMock = vi.fn(async (_url: string, _init?: RequestInit) =>
    new Response(body === undefined ? null : JSON.stringify(body), {
      status,
      headers: body === undefined ? {} : { 'content-type': 'application/json' },
    }),
  );
  vi.stubGlobal('fetch', fetchMock);
  return fetchMock;
}

afterEach(() => vi.unstubAllGlobals());

describe('clientFetch', () => {
  it('maps {error:{code}} with 409 to an ApiError with that code and status', async () => {
    respond(409, { error: { code: 'slug_taken', message: 'Slug is taken' } });
    const err = await clientFetch('/auth/web/signup', { method: 'POST', body: '{}' }).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(ApiError);
    expect(err).toBeInstanceOf(Error);
    expect((err as ApiError).status).toBe(409);
    expect((err as ApiError).code).toBe('slug_taken');
    expect((err as ApiError).message).toBe('Slug is taken');
  });

  it('always sends the CSRF header, same-origin credentials and the /api base', async () => {
    const f = respond(200, { ok: true });
    await clientFetch('/profile', { method: 'GET' });
    await clientFetch('/profile', { method: 'POST', body: JSON.stringify({ a: 1 }) });
    await clientFetch('/profile', { method: 'DELETE', headers: { 'x-mudarris-csrf': '0' } });
    expect(f).toHaveBeenCalledTimes(3);
    for (const [url, init] of f.mock.calls) {
      expect(url).toBe('/api/profile');
      expect(new Headers(init?.headers).get('x-mudarris-csrf')).toBe('1');
      expect(init?.credentials).toBe('same-origin');
    }
    expect(new Headers(f.mock.calls[1][1]?.headers).get('content-type')).toBe('application/json');
  });

  it('adds the bearer token when given and never forwards accessToken as an init key', async () => {
    const f = respond(200, { id: 1 });
    expect(await clientFetch<{ id: number }>('/auth/me', { accessToken: 'tok' })).toEqual({ id: 1 });
    const init = f.mock.calls[0][1] as RequestInit & { accessToken?: string };
    expect(new Headers(init.headers).get('authorization')).toBe('Bearer tok');
    expect(init.accessToken).toBeUndefined();
  });

  it('treats 204 as undefined', async () => {
    respond(204);
    await expect(clientFetch('/auth/password-reset/confirm', { method: 'POST', body: '{}' })).resolves.toBeUndefined();
  });

  it('non-JSON error bodies still become an ApiError with a fallback code', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response('<html>bad gateway</html>', { status: 502 })));
    const err = (await clientFetch('/x', {}).catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(502);
    expect(err.code).toBe('http_502');
  });

  it('sends /web-api/* paths to this app, not through the /api proxy', async () => {
    const f = respond(200, { revalidated: 'x' });
    await clientFetch('/web-api/revalidate', { method: 'POST' });
    expect(f.mock.calls[0]![0]).toBe('/web-api/revalidate');
    expect(new Headers(f.mock.calls[0]![1]!.headers).get('x-mudarris-csrf')).toBe('1');
  });
});
