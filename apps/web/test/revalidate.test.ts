import { beforeEach, describe, expect, it, vi } from 'vitest';

const revalidateTag = vi.fn();
const revalidatePath = vi.fn();
vi.mock('next/cache', () => ({ revalidateTag: (...a: unknown[]) => revalidateTag(...a), revalidatePath: (...a: unknown[]) => revalidatePath(...a) }));

const route = await import('@/app/web-api/revalidate/route');
const pricingRoute = await import('@/app/web-api/revalidate/pricing/route');
const { resetBuckets } = await import('@/lib/revalidate-limit');

const b64 = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
const jwt = (sub: string) => `${b64({ alg: 'HS256' })}.${b64({ sub, exp: 9999999999 })}.sig`;
const req = (token: string | null, body?: unknown, ip?: string) =>
  new Request('http://web/web-api/revalidate', {
    method: 'POST',
    headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...(ip ? { 'x-forwarded-for': ip } : {}), 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });

function api(status: number, body: unknown = { slug: 'mr-sami' }) {
  const f = vi.fn(async (_u: string, _i?: RequestInit) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } }));
  vi.stubGlobal('fetch', f);
  return f;
}

/** /profile answers `profile`; /public/t/<slug> answers `pub[slug]` (or fails with 503 when `pub` is a string 'fail'). */
function apiFull(profile: { slug: string }, pub: Record<string, unknown> | 'fail' = {}) {
  const f = vi.fn(async (u: string, _i?: RequestInit) => {
    const url = String(u);
    if (url.endsWith('/profile')) return new Response(JSON.stringify(profile), { status: 200 });
    if (pub === 'fail') throw new Error('down');
    const m = /\/public\/t\/([^/?]+)$/.exec(url);
    const body = m ? pub[m[1]!] : undefined;
    return body ? new Response(JSON.stringify(body), { status: 200 }) : new Response('{}', { status: 404 });
  });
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

  it('revalidates previous only when the API says it now redirects to the caller slug', async () => {
    const f = apiFull({ slug: 'new-name' }, { 'old-name': { kind: 'moved', slug: 'new-name' } });
    await route.POST(req(jwt('u1'), { previous: 'old-name' }));
    expect(revalidateTag.mock.calls.map((c) => c[0])).toEqual(['teacher:new-name', 'teacher:old-name']);
    expect(f.mock.calls.some((c) => /\/public\/t\/old-name$/.test(String(c[0])))).toBe(true);
    revalidateTag.mockReset();
    f.mockClear();
    await route.POST(req(jwt('u1'), { previous: '../x' }));
    expect(revalidateTag.mock.calls.map((c) => c[0])).toEqual(['teacher:new-name']);
    expect(f.mock.calls).toHaveLength(1);
  });

  it("ignores a previous that is another teacher's live page or redirects elsewhere", async () => {
    apiFull({ slug: 'mine' }, { victim: { kind: 'page', slug: 'victim' }, other: { kind: 'moved', slug: 'someone-else' } });
    for (const previous of ['victim', 'other', 'unknown']) {
      revalidateTag.mockReset();
      const res = await route.POST(req(jwt('u1'), { previous }, `9.9.9.${previous.length}`));
      expect(res.status).toBe(200);
      expect(revalidateTag.mock.calls.map((c) => c[0])).toEqual(['teacher:mine']);
    }
  });

  it('ignores previous when the check fails upstream, still revalidating the own slug', async () => {
    apiFull({ slug: 'mine' }, 'fail');
    const res = await route.POST(req(jwt('u1'), { previous: 'old-name' }));
    expect(res.status).toBe(200);
    expect(revalidateTag.mock.calls.map((c) => c[0])).toEqual(['teacher:mine']);
  });

  it('limits per client IP before any upstream call: forged tokens get 429 after 30, with no extra fetches', async () => {
    const f = api(401, { error: { code: 'unauthorized' } });
    for (let i = 0; i < 30; i++) expect((await route.POST(req(jwt('forged' + i), undefined, '1.2.3.4, 10.0.0.1'))).status).toBe(401);
    const calls = f.mock.calls.length;
    expect((await route.POST(req(jwt('forged-x'), undefined, '1.2.3.4'))).status).toBe(429);
    expect(f.mock.calls.length).toBe(calls);
    expect((await route.POST(req(jwt('forged-y'), undefined, '5.6.7.8'))).status).toBe(401);
  });

  it('401 without a token, and 401 when the API says 401 (nothing revalidated)', async () => {
    api(200);
    expect((await route.POST(req(null))).status).toBe(401);
    api(401, { error: { code: 'unauthorized', message: 'x' } });
    expect((await route.POST(req(jwt('u1')))).status).toBe(401);
    expect(revalidateTag).not.toHaveBeenCalled();
  });

  it('allows 10 calls a minute per verified teacher, the 11th is 429; another teacher is unaffected', async () => {
    api(200);
    for (let i = 0; i < 10; i++) expect((await route.POST(req(jwt('u1')))).status).toBe(200);
    expect((await route.POST(req(jwt('u1')))).status).toBe(429);
    api(200, { slug: 'other-teacher' });
    expect((await route.POST(req(jwt('u2')))).status).toBe(200);
  });

  it('an API failure other than 401 is a 502, never a revalidation', async () => {
    api(500, {});
    expect((await route.POST(req(jwt('u1')))).status).toBe(502);
    expect(revalidateTag).not.toHaveBeenCalled();
  });
});

describe('POST /web-api/revalidate/pricing', () => {
  it('drops the kept plans at once when the API accepts the caller as an admin', async () => {
    const f = api(200, { pricesPublic: true });
    const res = await pricingRoute.POST(req('admin-token'));
    expect(res.status).toBe(200);
    expect(String(f.mock.calls[0]![0])).toMatch(/\/admin\/billing\/settings$/);
    expect(new Headers(f.mock.calls[0]![1]!.headers).get('authorization')).toBe('Bearer admin-token');
    expect(revalidateTag).toHaveBeenCalledExactlyOnceWith('pricing', { expire: 0 });
  });

  it('drops nothing without a token, with one the API refuses, when the API fails, or past 30 calls from one address', async () => {
    const f = api(401, { error: { code: 'unauthorized' } });
    expect((await pricingRoute.POST(req(null))).status).toBe(401);
    expect(f).not.toHaveBeenCalled();
    expect((await pricingRoute.POST(req(jwt('teacher')))).status).toBe(401);
    api(500, {});
    expect((await pricingRoute.POST(req('admin-token'))).status).toBe(502);
    vi.stubGlobal('fetch', vi.fn(async () => { throw new Error('down'); }));
    expect((await pricingRoute.POST(req('admin-token'))).status).toBe(502);
    const ok = api(200);
    resetBuckets();
    for (let i = 0; i < 30; i++) await pricingRoute.POST(req('x', undefined, '1.2.3.4'));
    revalidateTag.mockReset();
    expect((await pricingRoute.POST(req('x', undefined, '1.2.3.4'))).status).toBe(429);
    expect(ok).toHaveBeenCalledTimes(30);
    expect(revalidateTag).not.toHaveBeenCalled();
  });
});
