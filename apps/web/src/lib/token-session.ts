// Shared core of the browser session clients (client only): lib/session.ts (teacher) and lib/admin-session.ts
// (platform admin) are thin wrappers, each with its own lock, BroadcastChannel, cookie path and in-memory token.
//
// - The access token lives in memory only: never localStorage/sessionStorage/cookies. A reload starts empty and
//   the first getToken() refreshes from the HttpOnly refresh cookie.
// - Refresh rotates the cookie and the API treats a rotated cookie presented again as reuse (it revokes the
//   whole session). So refreshes are serialised across tabs with navigator.locks, and within a tab concurrent
//   callers share one in-flight refresh. The new token is posted on the BroadcastChannel so other tabs adopt it
//   instead of refreshing again. Without Web Locks (very old browsers) the in-tab singleton still holds; the
//   API also coalesces identical in-flight cookies (WebSessionController.inflight).
import { ApiError, clientFetch } from './api';

/** A token expiring within this margin is treated as expired (clock skew + request time). */
const MARGIN_MS = 30_000;
/** Used when a token carries no readable `exp` (not expected from our API). */
const UNKNOWN_EXP_MS = 60_000;
/** Refresh/logout run inside the cross-tab lock: a hung request must not hold it (and every tab) forever. */
const LOCKED_REQUEST_TIMEOUT_MS = 15_000;

type Held = { token: string; exp: number };
type Message = { type: 'token'; accessToken: string } | { type: 'logout' };

export type TokenSessionConfig = {
  /** navigator.locks name serialising refresh/logout across tabs. */
  lock: string;
  /** BroadcastChannel name sharing tokens and logouts between tabs. */
  channel: string;
  /** API path that rotates the cookie and returns `{accessToken}`. */
  refreshPath: string;
  /** API path that revokes the cookie session. */
  logoutPath: string;
  /** Page the visitor is sent to (with `?next=`) when no session can be had. */
  loginUrl: string;
};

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

const expired = () => new ApiError(401, 'unauthorized', 'Session expired');

export function createTokenSession(cfg: TokenSessionConfig) {
  let held: Held | null = null;
  let inflight: Promise<string | null> | null = null;
  /** Bumped by logout (here or in another tab): a refresh that started before it must not resurrect the session. */
  let generation = 0;
  let channel: BroadcastChannel | null = null;
  let navigate: (url: string) => void = (url) => window.location.assign(url);

  function hold(token: string | null): void {
    held = token ? { token, exp: expiryOf(token) } : null;
  }

  function fresh(): string | null {
    return held && held.exp - Date.now() > MARGIN_MS ? held.token : null;
  }

  function bus(): BroadcastChannel | null {
    if (channel || typeof BroadcastChannel === 'undefined') return channel;
    channel = new BroadcastChannel(cfg.channel);
    channel.onmessage = (e: MessageEvent<Message>) => {
      const m = e.data;
      if (m?.type === 'token' && typeof m.accessToken === 'string') hold(m.accessToken);
      else if (m?.type === 'logout') {
        generation++; // a refresh in flight in this tab must not bring the logged-out session back
        hold(null);
      }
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

  /** Holds a freshly issued token and shares it with the other tabs. */
  function adopt(token: string): string {
    hold(token);
    announce({ type: 'token', accessToken: token });
    return token;
  }

  async function refreshNow(): Promise<string | null> {
    const gen = generation;
    try {
      const r = await clientFetch<{ accessToken: string }>(cfg.refreshPath, {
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
    if (locks?.request) return locks.request(cfg.lock, fn) as Promise<T>;
    return fn();
  }

  // Listen from module load: a tab that has not asked for a token yet must still adopt one another tab refreshed.
  if (typeof window !== 'undefined') bus();

  /** A valid access token (refreshing if it expires within 30 s), or null when the session is gone. */
  function getToken(): Promise<string | null> {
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

  function toLogin(): void {
    const here = `${window.location.pathname}${window.location.search}`;
    navigate(`${cfg.loginUrl}?next=${encodeURIComponent(here)}`);
  }

  /** API call with the bearer token; one retry with a refreshed token after a 401, then the login page. */
  async function fetchAuthed<T>(path: string, init: RequestInit = {}): Promise<T> {
    const token = await getToken();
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
      const next = await getToken();
      if (!next) {
        toLogin();
        throw e;
      }
      return clientFetch<T>(path, { ...init, accessToken: next });
    }
  }

  /** Revokes the cookie session (under the refresh lock, so it never races a rotation) and forgets the token. */
  async function logout(): Promise<void> {
    generation++;
    hold(null);
    try {
      await withLock(() =>
        clientFetch<void>(cfg.logoutPath, { method: 'POST', signal: AbortSignal.timeout(LOCKED_REQUEST_TIMEOUT_MS) }),
      );
    } catch {
      // the local session ends regardless
    } finally {
      hold(null);
      announce({ type: 'logout' });
    }
  }

  /** Test seams only (not used by app code). */
  const testing = {
    setAccessToken: (t: string | null) => hold(t),
    peek: () => held?.token ?? null,
    generation: () => generation,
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

  return { getToken, fetchAuthed, adopt, logout, testing };
}
