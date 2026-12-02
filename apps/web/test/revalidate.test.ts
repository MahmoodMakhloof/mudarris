import { beforeEach, describe, expect, it, vi } from 'vitest';

const revalidateTag = vi.fn();
const revalidatePath = vi.fn();
vi.mock('next/cache', () => ({ revalidateTag: (...a: unknown[]) => revalidateTag(...a), revalidatePath: (...a: unknown[]) => revalidatePath(...a) }));

const route = await import('@/app/web-api/revalidate/route');
const { resetBuckets } = await import('@/lib/revalidate-limit');

const b64 = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
const jwt = (sub: string) => `${b64({ alg: 'HS256' })}.${b64({ sub, exp: 9999999999 })}.sig`;
const req = (token: string | null, body?: unknown) =>
  new Request('http://web/web-api/revalidate', {
    method: 'POST',
    headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });

function api(status: number, body: unknown = { slug: 'mr-sami' }) {
  const f = vi.fn(async (_u: string, _i?: RequestInit) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } }));
  vi.stubGlobal('fetch', f);
  return f;
}

beforeEach(() => {
  revalidateTag.mockReset();
  revalidatePath.mockReset();
  resetBuckets();
});

describe('POST /web-api/revalidate', () => {
  it('asks the API with the bearer token, then revalidates tag and path of the current slug (immediate expiry)', async () => {
    const f = api(200);
    const res = await route.POST(req(jwt('u1')));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ revalidated: 'mr-sami' });
    expect(String(f.mock.calls[0]![0])).toMatch(/\/profile$/);
    expect(new Headers(f.mock.calls[0]![1]!.headers).get('authorization')).toBe(`Bearer ${jwt('u1')}`);
    expect(revalidateTag).toHaveBeenCalledWith('teacher:mr-sami', { expire: 0 });
    expect(revalidatePath).toHaveBeenCalledWith('/mr-sami');
  });

  it('also revalidates a valid previous slug after a rename, and ignores an invalid one', async () => {
    api(200, { slug: 'new-name' });
    await route.POST(req(jwt('u1'), { previous: 'old-name' }));
    expect(revalidateTag.mock.calls.map((c) => c[0])).toEqual(['teacher:new-name', 'teacher:old-name']);
    revalidateTag.mockReset();
    await route.POST(req(jwt('u1'), { previous: '../x' }));
    expect(revalidateTag.mock.calls.map((c) => c[0])).toEqual(['teacher:new-name']);
  });

  it('401 without a token, and 401 when the API says 401 (nothing revalidated)', async () => {
    api(200);
    expect((await route.POST(req(null))).status).toBe(401);
    api(401, { error: { code: 'unauthorized', message: 'x' } });
    expect((await route.POST(req(jwt('u1')))).status).toBe(401);
    expect(revalidateTag).not.toHaveBeenCalled();
  });

  it('allows 10 calls a minute per sub, the 11th is 429; another sub is unaffected', async () => {
    api(200);
    for (let i = 0; i < 10; i++) expect((await route.POST(req(jwt('u1')))).status).toBe(200);
    expect((await route.POST(req(jwt('u1')))).status).toBe(429);
    expect((await route.POST(req(jwt('u2')))).status).toBe(200);
  });

  it('an API failure other than 401 is a 502, never a revalidation', async () => {
    api(500, {});
    expect((await route.POST(req(jwt('u1')))).status).toBe(502);
    expect(revalidateTag).not.toHaveBeenCalled();
  });
});
