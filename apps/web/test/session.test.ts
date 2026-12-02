// @vitest-environment jsdom
// The brief names happy-dom; jsdom is the DOM env already installed (no new dev dependency). Same assertions.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

type Session = typeof import('../src/lib/session');

function b64url(o: unknown): string {
  return Buffer.from(JSON.stringify(o)).toString('base64').replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
}
/** A JWT-shaped token whose `exp` is `inSeconds` from now (signature is irrelevant to the client). */
function jwt(inSeconds: number, sub = 'u1'): string {
  return `${b64url({ alg: 'HS256', typ: 'JWT' })}.${b64url({ sub, exp: Math.floor(Date.now() / 1000) + inSeconds })}.sig`;
}

/** A serialising navigator.locks double (exclusive mode, FIFO per name), shared by every "tab" in the test. */
function installLocks() {
  const tails = new Map<string, Promise<unknown>>();
  const request = vi.fn((name: string, cb: (lock: { name: string }) => Promise<unknown>) => {
    const prev = tails.get(name) ?? Promise.resolve();
    const run = prev.then(() => cb({ name }));
    tails.set(
      name,
      run.catch(() => undefined),
    );
    return run;
  });
  Object.defineProperty(navigator, 'locks', { value: { request }, configurable: true });
  return request;
}

function json(status: number, body?: unknown): Response {
  return new Response(body === undefined ? null : JSON.stringify(body), {
    status,
    headers: body === undefined ? {} : { 'content-type': 'application/json' },
  });
}

/**
 * A fake API with real rotation semantics: one shared cookie jar (like a browser profile), the cookie read when
 * the request starts, rotated when it ends. A refresh that presents an already-rotated cookie is reuse -> 401,
 * exactly what the server does (and then revokes the session).
 */
function fakeApi(opts: { refresh?: 'ok' | 'unauthorized'; mustChange?: boolean; resource?: (auth: string | null, n: number) => Response } = {}) {
  const state = { cookie: 1, inflight: 0, maxInflight: 0, refreshes: 0, reused: 0, issued: [] as string[], resourceCalls: 0 };
  const fetchMock = vi.fn(async (url: string, init: RequestInit = {}) => {
    const h = new Headers(init.headers);
    if (url === '/api/auth/web/refresh') {
      state.refreshes++;
      const presented = state.cookie;
      state.inflight++;
      state.maxInflight = Math.max(state.maxInflight, state.inflight);
      await new Promise((r) => setTimeout(r, 15));
      state.inflight--;
      if (opts.refresh === 'unauthorized') return json(401, { error: { code: 'unauthorized', message: 'Session expired' } });
      if (presented !== state.cookie) {
        state.reused++;
        return json(401, { error: { code: 'unauthorized', message: 'Session expired' } });
      }
      state.cookie++;
      const t = jwt(900, `u1-${state.cookie}`);
      state.issued.push(t);
      return json(200, { accessToken: t });
    }
    if (url === '/api/auth/web/login')
      return json(200, { accessToken: jwt(900, 'login'), user: {}, tenant: {}, mustChangePassword: opts.mustChange === true });
    if (url === '/api/auth/web/logout') return json(204);
    if (url.startsWith('/api/resource')) {
      state.resourceCalls++;
      return opts.resource ? opts.resource(h.get('authorization'), state.resourceCalls) : json(200, { ok: true });
    }
    return json(404, { error: { code: 'not_found', message: url } });
  });
  vi.stubGlobal('fetch', fetchMock);
  return { state, fetchMock };
}

async function freshTab(): Promise<Session> {
  vi.resetModules();
  return import('../src/lib/session');
}

const tabs: Session[] = [];
async function tab(): Promise<Session> {
  const s = await freshTab();
  tabs.push(s);
  return s;
}

const refreshCalls = (f: ReturnType<typeof vi.fn>) => f.mock.calls.filter(([u]) => u === '/api/auth/web/refresh');

beforeEach(() => {
  installLocks();
});

afterEach(() => {
  for (const t of tabs.splice(0)) t.__testing.reset();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('getAccessToken', () => {
  it('two concurrent calls with an expired token send exactly one POST /api/auth/web/refresh, under the mdr-refresh lock', async () => {
    const { fetchMock } = fakeApi();
    const s = await tab();
    s.__testing.setAccessToken(jwt(10)); // expires in 10 s: inside the 30 s margin
    const [a, b] = await Promise.all([s.getAccessToken(), s.getAccessToken()]);
    expect(refreshCalls(fetchMock)).toHaveLength(1);
    expect(a).toBe(b);
    expect(a).not.toBeNull();
    const [, init] = refreshCalls(fetchMock)[0];
    expect((init as RequestInit).method).toBe('POST');
    expect((init as RequestInit).credentials).toBe('same-origin');
    expect(new Headers((init as RequestInit).headers).get('x-mudarris-csrf')).toBe('1');
    expect((navigator as Navigator & { locks: { request: ReturnType<typeof vi.fn> } }).locks.request).toHaveBeenCalledWith(
      'mdr-refresh',
      expect.any(Function),
    );
  });

  it('returns the in-memory token without a request while it is valid for more than 30 s', async () => {
    const { fetchMock } = fakeApi();
    const s = await tab();
    const t = jwt(600);
    s.__testing.setAccessToken(t);
    expect(await s.getAccessToken()).toBe(t);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('a 401 from refresh resolves null', async () => {
    fakeApi({ refresh: 'unauthorized' });
    const s = await tab();
    expect(await s.getAccessToken()).toBeNull();
  });

  it('two tabs refreshing at once never overlap and never present a rotated cookie', async () => {
    const { state } = fakeApi();
    const a = await tab();
    const b = await tab();
    const [ta, tb] = await Promise.all([a.getAccessToken(), b.getAccessToken(), a.getAccessToken(), b.getAccessToken()]);
    expect(ta).not.toBeNull();
    expect(tb).not.toBeNull();
    expect(state.maxInflight).toBe(1);
    expect(state.reused).toBe(0);
  });

  it('control: without the lock (fallback), two tabs would trip reuse detection', async () => {
    Object.defineProperty(navigator, 'locks', { value: undefined, configurable: true });
    const { state } = fakeApi();
    const a = await tab();
    const b = await tab();
    await Promise.all([a.getAccessToken(), b.getAccessToken()]);
    expect(state.reused).toBe(1); // documents why the cross-tab lock is required
  });

  it('another tab adopts the refreshed token from BroadcastChannel mdr-auth without its own refresh', async () => {
    const { fetchMock } = fakeApi();
    const a = await tab();
    const b = await tab();
    const t = await a.getAccessToken();
    await vi.waitFor(() => expect(b.__testing.peek()).toBe(t));
    expect(await b.getAccessToken()).toBe(t);
    expect(refreshCalls(fetchMock)).toHaveLength(1);
  });
});

describe('authedFetch', () => {
  it('retries once with a refreshed token after a 401', async () => {
    const old = jwt(600, 'old');
    const { fetchMock, state } = fakeApi({
      resource: (auth) => (auth === `Bearer ${old}` ? json(401, { error: { code: 'unauthorized', message: 'x' } }) : json(200, { ok: 1 })),
    });
    const s = await tab();
    s.__testing.setAccessToken(old);
    await expect(s.authedFetch<{ ok: number }>('/resource')).resolves.toEqual({ ok: 1 });
    expect(state.resourceCalls).toBe(2);
    expect(refreshCalls(fetchMock)).toHaveLength(1);
    const last = fetchMock.mock.calls.at(-1)!;
    expect(new Headers((last[1] as RequestInit).headers).get('authorization')).toBe(`Bearer ${state.issued[0]}`);
  });

  it('retries only once: a second 401 is thrown, not looped', async () => {
    const { state } = fakeApi({ resource: () => json(401, { error: { code: 'unauthorized', message: 'x' } }) });
    const s = await tab();
    s.__testing.setAccessToken(jwt(600));
    s.__testing.setNavigate(() => undefined);
    await expect(s.authedFetch('/resource')).rejects.toMatchObject({ status: 401 });
    expect(state.resourceCalls).toBe(2);
  });

  it('concurrent 401s share one refresh', async () => {
    const old = jwt(600, 'old');
    const { fetchMock } = fakeApi({
      resource: (auth) => (auth === `Bearer ${old}` ? json(401, { error: { code: 'unauthorized', message: 'x' } }) : json(200, { ok: 1 })),
    });
    const s = await tab();
    s.__testing.setAccessToken(old);
    await Promise.all([s.authedFetch('/resource?a'), s.authedFetch('/resource?b'), s.authedFetch('/resource?c')]);
    expect(refreshCalls(fetchMock)).toHaveLength(1);
  });

  it('redirects to /login?next=<current path> when the refresh fails', async () => {
    fakeApi({ refresh: 'unauthorized' });
    const s = await tab();
    const nav = vi.fn();
    s.__testing.setNavigate(nav);
    window.history.replaceState(null, '', '/dashboard/page?tab=2');
    await expect(s.authedFetch('/resource')).rejects.toMatchObject({ status: 401 });
    expect(nav).toHaveBeenCalledWith(`/login?next=${encodeURIComponent('/dashboard/page?tab=2')}`);
  });
});

describe('login / logout and storage', () => {
  it('login posts to /api/auth/web/login with the CSRF header and keeps the token in memory only', async () => {
    const { fetchMock } = fakeApi();
    const setItem = vi.spyOn(Storage.prototype, 'setItem');
    const s = await tab();
    const r = await s.login('a@b.co', 'secret123');
    expect(r.mustChangePassword).toBe(false);
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe('/api/auth/web/login');
    expect(JSON.parse((init as RequestInit).body as string)).toEqual({ email: 'a@b.co', password: 'secret123' });
    expect(new Headers((init as RequestInit).headers).get('x-mudarris-csrf')).toBe('1');
    expect((init as RequestInit).credentials).toBe('same-origin');
    expect(s.__testing.peek()).not.toBeNull();
    expect(setItem).not.toHaveBeenCalled();
    expect(document.cookie).toBe('');
  });

  it('logout clears the in-memory token even when the request fails', async () => {
    fakeApi();
    const s = await tab();
    await s.login('a@b.co', 'secret123');
    vi.stubGlobal('fetch', vi.fn(async () => json(500)));
    await s.logout();
    expect(s.__testing.peek()).toBeNull();
  });
});

describe('safeNext', () => {
  it('keeps same-origin paths only', async () => {
    const s = await tab();
    for (const ok of ['/dashboard/x?y=1', '/settings#a']) expect(s.safeNext(ok)).toBe(ok);
    for (const bad of ['//evil.com', '/\\evil.com', 'https://evil.com', 'evil.com', '', null, undefined, '/\nx', '/\t/evil.com'])
      expect(s.safeNext(bad)).toBe('/dashboard');
  });
});

describe('fix round 1', () => {
  it('M1: refresh and logout carry an abort timeout signal so a hung request cannot hold the cross-tab lock', async () => {
    const { fetchMock } = fakeApi();
    const s = await tab();
    await s.getAccessToken();
    await s.logout();
    const refresh = refreshCalls(fetchMock)[0][1] as RequestInit;
    const out = fetchMock.mock.calls.find(([u]) => u === '/api/auth/web/logout')![1] as RequestInit;
    expect(refresh.signal).toBeInstanceOf(AbortSignal);
    expect(out.signal).toBeInstanceOf(AbortSignal);
  });

  it('M3: login with mustChangePassword neither holds nor broadcasts the token', async () => {
    fakeApi({ mustChange: true });
    const a = await tab();
    const b = await tab();
    const r = await a.login('a@b.co', 'secret123');
    expect(r.mustChangePassword).toBe(true);
    expect(a.__testing.peek()).toBeNull();
    await new Promise((res) => setTimeout(res, 30));
    expect(b.__testing.peek()).toBeNull();
  });

  it('M2: a refresh that lands after logout (no Web Locks) is discarded', async () => {
    Object.defineProperty(navigator, 'locks', { value: undefined, configurable: true });
    fakeApi();
    const s = await tab();
    const pending = s.getAccessToken();
    await s.logout();
    expect(await pending).toBeNull();
    expect(s.__testing.peek()).toBeNull();
  });

  it('W-M5: a logout broadcast from another tab bumps this tab generation and clears its token', async () => {
    fakeApi();
    const a = await tab();
    const b = await tab();
    a.__testing.setAccessToken(jwt(600));
    const before = a.__testing.generation();
    await b.logout();
    await vi.waitFor(() => expect(a.__testing.peek()).toBeNull());
    expect(a.__testing.generation()).toBe(before + 1);
  });
});
