// Browser session client for the platform admin UI (client only). A thin wrapper over lib/token-session.ts with
// its own lock (`mdr-admin-refresh`), BroadcastChannel (`mdr-admin`), HttpOnly cookie (`mdr_admin_rt`, path
// /api/admin/auth) and in-memory access token. The admin and teacher sessions never share state.
import { createTokenSession } from './token-session';
import { clientFetch } from './api';

const session = createTokenSession({
  lock: 'mdr-admin-refresh',
  channel: 'mdr-admin',
  refreshPath: '/admin/auth/refresh',
  logoutPath: '/admin/auth/logout',
  loginUrl: '/admin/login',
});

export const getAdminToken = session.getToken;

/** API call with the admin bearer token; one retry with a refreshed token after a 401, then /admin/login. */
export const adminFetch = session.fetchAuthed;

export type AdminIdentity = { id: string; email: string } & Record<string, unknown>;

export async function adminLogin(email: string, password: string, totp: string): Promise<AdminIdentity> {
  const r = await clientFetch<{ accessToken: string; admin: AdminIdentity }>('/admin/auth/login', {
    method: 'POST',
    body: JSON.stringify({ email, password, totp }),
  });
  session.adopt(r.accessToken);
  return r.admin;
}

/** Same-origin admin path to return to after login; anything else lands on /admin. */
export function safeAdminNext(next: string | null | undefined): string {
  if (typeof next !== 'string' || !/^\/admin(\/|$|\?)/.test(next)) return '/admin';
  // The login page itself is never a destination (it would loop a signed-in admin back to the form).
  if (/^\/admin\/login(\/|$|\?|#)/.test(next)) return '/admin';
  // eslint-disable-next-line no-control-regex
  if (/[\u0000-\u001f\u007f\\]/.test(next) || next.startsWith('//')) return '/admin';
  return next;
}

/** Revokes the cookie session (under the refresh lock, so it never races a rotation) and forgets the token. */
export const adminLogout = session.logout;

/** Test seams only (not used by app code). */
export const __testing = session.testing;
