// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

type Mod = typeof import('../src/lib/admin-session');

function b64url(o: unknown): string {
  return Buffer.from(JSON.stringify(o)).toString('base64').replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
}
const jwt = (inSeconds: number) => `${b64url({ alg: 'HS256' })}.${b64url({ sub: 'a1', sid: 's1', exp: Math.floor(Date.now() / 1000) + inSeconds })}.sig`;
const json = (status: number, body?: unknown) =>
  new Response(body === undefined ? null : JSON.stringify(body), { status, headers: body === undefined ? {} : { 'content-type': 'application/json' } });

function installLocks() {
  const tails = new Map<string, Promise<unknown>>();
  const request = vi.fn((name: string, cb: (l: { name: string }) => Promise<unknown>) => {
    const run = (tails.get(name) ?? Promise.resolve()).then(() => cb({ name }));
    tails.set(name, run.catch(() => undefined));
    return run;
  });
  Object.defineProperty(navigator, 'locks', { value: { request }, configurable: true });
  return request;
}

let mod: Mod;
beforeEach(async () => {
  vi.resetModules();
  mod = await import('../src/lib/admin-session');
  mod.__testing.reset();
});
afterEach(() => {
  vi.unstubAllGlobals();
  mod.__testing.reset();
});

describe('admin session client', () => {
  it('two concurrent refreshes send one POST /api/admin/auth/refresh under mdr-admin-refresh (not the teacher lock)', async () => {
    const locks = installLocks();
    const fetchMock = vi.fn(async () => {
      await new Promise((r) => setTimeout(r, 10));
      return json(200, { accessToken: jwt(900) });
    });
    vi.stubGlobal('fetch', fetchMock);
    const [a, b] = await Promise.all([mod.getAdminToken(), mod.getAdminToken()]);
    expect(a).toBe(b);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect((fetchMock.mock.calls[0] as unknown as [string, RequestInit])[0]).toBe('/api/admin/auth/refresh');
    expect(locks.mock.calls.map((c) => c[0])).toEqual(['mdr-admin-refresh']);
    expect(locks.mock.calls[0]![0]).not.toBe('mdr-refresh');
    expect((fetchMock.mock.calls[0] as unknown as [string, RequestInit])[1].signal).toBeInstanceOf(AbortSignal);
  });

  it('login posts email/password/totp with the CSRF header and holds the token in memory only', async () => {
    const fetchMock = vi.fn(async () => json(200, { accessToken: jwt(900), admin: { id: 'a1', email: 'o@x.io' } }));
    vi.stubGlobal('fetch', fetchMock);
    await mod.adminLogin('o@x.io', 'pw', '123456');
    const [url, init] = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toBe('/api/admin/auth/login');
    expect(new Headers(init.headers).get('x-mudarris-csrf')).toBe('1');
    expect(init.credentials).toBe('same-origin');
    expect(JSON.parse(init.body as string)).toEqual({ email: 'o@x.io', password: 'pw', totp: '123456' });
    expect(mod.__testing.peek()).toBeTruthy();
    expect(localStorage.length + sessionStorage.length).toBe(0);
  });

  it('adminFetch retries once after a 401, and goes to /admin/login when refresh fails', async () => {
    mod.__testing.setAccessToken(jwt(900));
    const nav = vi.fn();
    mod.__testing.setNavigate(nav);
    const fetchMock = vi.fn(async (url: string) => {
      if (url === '/api/admin/stats') return json(401, { error: { code: 'unauthorized', message: 'x' } });
      return json(401, { error: { code: 'unauthorized', message: 'x' } }); // refresh
    });
    vi.stubGlobal('fetch', fetchMock);
    await expect(mod.adminFetch('/admin/stats')).rejects.toMatchObject({ status: 401 });
    expect(nav).toHaveBeenCalledWith(expect.stringMatching(/^\/admin\/login\?next=/));
  });

  it('safeAdminNext keeps only /admin paths', () => {
    expect(mod.safeAdminNext('/admin/tenants/x?y=1')).toBe('/admin/tenants/x?y=1');
    expect(mod.safeAdminNext('//evil.com')).toBe('/admin');
    expect(mod.safeAdminNext('/dashboard')).toBe('/admin');
    expect(mod.safeAdminNext('/admin\\x')).toBe('/admin');
    expect(mod.safeAdminNext(null)).toBe('/admin');
    expect(mod.safeAdminNext('/admin/login')).toBe('/admin');
    expect(mod.safeAdminNext('/admin/login?next=/admin/x')).toBe('/admin');
    expect(mod.safeAdminNext('/admin/loginx')).toBe('/admin/loginx');
  });

  it('logout posts /api/admin/auth/logout and clears the token even on failure', async () => {
    mod.__testing.setAccessToken(jwt(900));
    vi.stubGlobal('fetch', vi.fn(async () => { throw new Error('net'); }));
    await mod.adminLogout();
    expect(mod.__testing.peek()).toBeNull();
  });
});
