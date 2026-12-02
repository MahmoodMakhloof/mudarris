// Browser session client for the teacher web app (client only).
//
// - The access token lives in this module's memory only: never localStorage/sessionStorage/cookies.
//   A reload starts empty and the first getAccessToken() refreshes from the HttpOnly `mdr_rt` cookie.
// - Refresh rotates the cookie and the API treats a rotated cookie presented again as reuse (it revokes the
//   whole session). So refreshes are serialised across tabs with navigator.locks ('mdr-refresh'), and within a
//   tab concurrent callers share one in-flight refresh. The new token is posted on BroadcastChannel('mdr-auth')
//   so other tabs adopt it instead of refreshing again. Without Web Locks (very old browsers) the in-tab
//   singleton still holds; the API also coalesces identical in-flight cookies (WebSessionController.inflight).
import { ApiError, clientFetch } from './api';

const LOCK = 'mdr-refresh';
const CHANNEL = 'mdr-auth';
/** A token expiring within this margin is treated as expired (clock skew + request time). */
const MARGIN_MS = 30_000;
/** Used when a token carries no readable `exp` (not expected from our API). */
const UNKNOWN_EXP_MS = 60_000;
/** Refresh/logout run inside the cross-tab lock: a hung request must not hold it (and every tab) forever. */
const LOCKED_REQUEST_TIMEOUT_MS = 15_000;

type Held = { token: string; exp: number };
type Message = { type: 'token'; accessToken: string } | { type: 'logout' };

let held: Held | null = null;
let inflight: Promise<string | null> | null = null;
/** Bumped by logout: a refresh that started before it must not resurrect the session (no-Web-Locks race). */
let generation = 0;
let channel: BroadcastChannel | null = null;
let navigate: (url: string) => void = (url) => window.location.assign(url);

function expiryOf(token: string): number {
  try {
    const part = token.split('.')[1];
    if (part) {
      const b64 = part.replace(/-/g, '+').replace(/_/g, '/');
      const payload = JSON.parse(atob(b64.padEnd(b64.length + ((4 - (b64.length % 4)) % 4), '='))) as { exp?: unknown };
      if (typeof payload.exp === 'number') return payload.exp * 1000;
    }
  } catch {
    // fall through
  }
  return Date.now() + UNKNOWN_EXP_MS;
}

function hold(token: string | null): void {
  held = token ? { token, exp: expiryOf(token) } : null;
}

function fresh(): string | null {
  return held && held.exp - Date.now() > MARGIN_MS ? held.token : null;
}

function bus(): BroadcastChannel | null {
  if (channel || typeof BroadcastChannel === 'undefined') return channel;
  channel = new BroadcastChannel(CHANNEL);
  channel.onmessage = (e: MessageEvent<Message>) => {
    const m = e.data;
    if (m?.type === 'token' && typeof m.accessToken === 'string') hold(m.accessToken);
    else if (m?.type === 'logout') hold(null);
  };
  // Node (tests) keeps the process alive on an open channel; browsers have no unref.
  (channel as BroadcastChannel & { unref?: () => void }).unref?.();
  return channel;
}

function announce(m: Message): void {
  try {
    bus()?.postMessage(m);
  } catch {
    // a closed channel must never break auth
  }
}

function adopt(token: string): string {
  hold(token);
  announce({ type: 'token', accessToken: token });
  return token;
}

async function refreshNow(): Promise<string | null> {
  const gen = generation;
  try {
    const r = await clientFetch<{ accessToken: string }>('/auth/web/refresh', {
      method: 'POST',
      signal: AbortSignal.timeout(LOCKED_REQUEST_TIMEOUT_MS),
    });
    if (gen !== generation) return null; // logged out meanwhile
    return adopt(r.accessToken);
  } catch (e) {
    if (e instanceof ApiError && e.status === 401) {
      hold(null);
      return null;
    }
    throw e;
  }
}

function withLock<T>(fn: () => Promise<T>): Promise<T> {
  const locks = typeof navigator !== 'undefined' ? (navigator as Navigator & { locks?: LockManager }).locks : undefined;
  if (locks?.request) return locks.request(LOCK, fn) as Promise<T>;
  return fn();
}

// Listen from module load: a tab that has not asked for a token yet must still adopt one another tab refreshed.
if (typeof window !== 'undefined') bus();

/** A valid access token (refreshing if it expires within 30 s), or null when the session is gone. */
export function getAccessToken(): Promise<string | null> {
  bus();
  const t = fresh();
  if (t) return Promise.resolve(t);
  if (!inflight) {
    inflight = withLock(async () => fresh() ?? refreshNow()).finally(() => {
      inflight = null;
    });
  }
  return inflight;
}

/** Same-origin page path to return to after login: must start with `/`, never `//` or `/\`, no control chars. */
export function safeNext(next: string | null | undefined): string {
  if (typeof next !== 'string' || !next.startsWith('/') || next.startsWith('//') || next.startsWith('/\\')) return '/dashboard';
  // eslint-disable-next-line no-control-regex
  if (/[\u0000-\u001f\u007f]/.test(next)) return '/dashboard';
  return next;
}

function toLogin(): void {
  const here = `${window.location.pathname}${window.location.search}`;
  navigate(`/login?next=${encodeURIComponent(here)}`);
}

const expired = () => new ApiError(401, 'unauthorized', 'Session expired');

/** API call with the bearer token; one retry with a refreshed token after a 401, then /login. */
export async function authedFetch<T>(path: string, init: RequestInit = {}): Promise<T> {
  const token = await getAccessToken();
  if (!token) {
    toLogin();
    throw expired();
  }
  try {
    return await clientFetch<T>(path, { ...init, accessToken: token });
  } catch (e) {
    if (!(e instanceof ApiError && e.status === 401)) throw e;
    // Drop the rejected token unless a concurrent caller already replaced it; then all 401s share one refresh.
    if (held?.token === token) hold(null);
    const next = await getAccessToken();
    if (!next) {
      toLogin();
      throw e;
    }
    return clientFetch<T>(path, { ...init, accessToken: next });
  }
}

export type SessionUser = { id: string; email: string; displayName?: string } & Record<string, unknown>;
export type SessionTenant = { id: string; slug?: string | null } & Record<string, unknown>;
type SessionBody = { accessToken: string; user: SessionUser; tenant: SessionTenant };

export async function login(
  email: string,
  password: string,
): Promise<{ user: SessionUser; tenant: SessionTenant; mustChangePassword: boolean }> {
  const r = await clientFetch<SessionBody & { mustChangePassword?: boolean }>('/auth/web/login', {
    method: 'POST',
    body: JSON.stringify({ email, password }),
  });
  const mustChangePassword = r.mustChangePassword === true;
  // A must-change session is ended by the caller; never hold or share its token.
  if (!mustChangePassword) adopt(r.accessToken);
  return { user: r.user, tenant: r.tenant, mustChangePassword };
}

export type SignupInput = {
  email: string;
  password: string;
  teacherName: string;
  displayName: string;
  acceptTerms: true;
  slug?: string;
  turnstileToken?: string;
};

export async function signup(input: SignupInput): Promise<{ user: SessionUser; tenant: SessionTenant }> {
  const r = await clientFetch<SessionBody>('/auth/web/signup', { method: 'POST', body: JSON.stringify(input) });
  adopt(r.accessToken);
  return { user: r.user, tenant: r.tenant };
}

/** Revokes the cookie session (under the refresh lock, so it never races a rotation) and forgets the token. */
export async function logout(): Promise<void> {
  generation++;
  hold(null);
  try {
    await withLock(() =>
      clientFetch<void>('/auth/web/logout', { method: 'POST', signal: AbortSignal.timeout(LOCKED_REQUEST_TIMEOUT_MS) }),
    );
  } catch {
    // the local session ends regardless
  } finally {
    hold(null);
    announce({ type: 'logout' });
  }
}

/** Test seams only (not used by app code). */
export const __testing = {
  setAccessToken: (t: string | null) => hold(t),
  peek: () => held?.token ?? null,
  setNavigate: (fn: (url: string) => void) => {
    navigate = fn;
  },
  reset: () => {
    held = null;
    inflight = null;
    generation = 0;
    channel?.close();
    channel = null;
    navigate = (url) => window.location.assign(url);
  },
};
