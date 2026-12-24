// Browser session client for the teacher web app (client only). A thin wrapper over lib/token-session.ts, which
// holds the shared logic (in-memory token, cross-tab refresh lock 'mdr-refresh', BroadcastChannel 'mdr-auth',
// reuse-safe rotation); this module adds the teacher endpoints and `mdr_rt` cookie routes.
import { createTokenSession } from './token-session';
import { clientFetch } from './api';
import type { Honorific } from './labels';

const session = createTokenSession({
  lock: 'mdr-refresh',
  channel: 'mdr-auth',
  refreshPath: '/auth/web/refresh',
  logoutPath: '/auth/web/logout',
  loginUrl: '/login',
});

/** A valid access token (refreshing if it expires within 30 s), or null when the session is gone. */
export const getAccessToken = session.getToken;

/** Same-origin page path to return to after login: must start with `/`, never `//` or `/\`, no control chars. */
export function safeNext(next: string | null | undefined): string {
  if (typeof next !== 'string' || !next.startsWith('/') || next.startsWith('//') || next.startsWith('/\\')) return '/dashboard';
  // eslint-disable-next-line no-control-regex
  if (/[\u0000-\u001f\u007f]/.test(next)) return '/dashboard';
  return next;
}

/** API call with the bearer token; one retry with a refreshed token after a 401, then /login. */
export const authedFetch = session.fetchAuthed;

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
  if (!mustChangePassword) session.adopt(r.accessToken);
  return { user: r.user, tenant: r.tenant, mustChangePassword };
}

export type SignupInput = {
  email: string;
  password: string;
  teacherName: string;
  displayName: string;
  /** The title chosen on the form; it wins over one typed into the name. */
  honorific?: Honorific;
  /** His own number, for whoever runs the platform; never on his page. */
  phone?: string;
  acceptTerms: true;
  slug?: string;
  /** Referral code from the share link. */
  ref?: string;
  turnstileToken?: string;
};

export async function signup(input: SignupInput): Promise<{ user: SessionUser; tenant: SessionTenant }> {
  const r = await clientFetch<SessionBody>('/auth/web/signup', { method: 'POST', body: JSON.stringify(input) });
  session.adopt(r.accessToken);
  return { user: r.user, tenant: r.tenant };
}

/** Revokes the cookie session (under the refresh lock, so it never races a rotation) and forgets the token. */
export const logout = session.logout;

/** Test seams only (not used by app code). */
export const __testing = session.testing;
