import type { Env } from '../config/env';

/** The web refresh-token cookie (HttpOnly; never readable by page scripts). */
export const WEB_REFRESH_COOKIE = 'mdr_rt';

/** Cookie header -> name/value map (first occurrence wins, as the most specific path comes first). No prototype. */
export function parseCookies(header: string | undefined): Record<string, string> {
  const out: Record<string, string> = Object.create(null) as Record<string, string>;
  if (!header) return out;
  for (const part of header.split(';')) {
    const eq = part.indexOf('=');
    if (eq < 0) continue;
    const name = part.slice(0, eq).trim();
    if (!name || name in out) continue;
    let value = part.slice(eq + 1).trim();
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) value = value.slice(1, -1);
    try {
      out[name] = decodeURIComponent(value);
    } catch {
      out[name] = value;
    }
  }
  return out;
}

export interface CookieScope {
  path: string;
  secure: boolean;
}

// Token values are base64url; anything else could smuggle attributes into Set-Cookie.
const SAFE_VALUE = /^[A-Za-z0-9._~-]+$/;
const attrs = (s: CookieScope) => `Path=${s.path}; HttpOnly${s.secure ? '; Secure' : ''}; SameSite=Strict`;

/** `name=value; Max-Age=..; Path=..; HttpOnly; [Secure;] SameSite=Strict`. */
export function refreshCookieHeader(name: string, value: string, s: CookieScope & { maxAgeSeconds: number }): string {
  if (!SAFE_VALUE.test(value)) throw new Error('unsafe cookie value');
  return `${name}=${value}; Max-Age=${s.maxAgeSeconds}; ${attrs(s)}`;
}

/** Deletes the cookie: same name, path and flags, empty value, Max-Age=0. */
export function clearCookieHeader(name: string, s: CookieScope): string {
  return `${name}=; Max-Age=0; ${attrs(s)}`;
}

/** The browser-side path of /auth/web (the API sits under WEB_COOKIE_PATH_PREFIX behind Caddy). */
export const webCookiePath = (env: Pick<Env, 'WEB_COOKIE_PATH_PREFIX'>) => `${env.WEB_COOKIE_PATH_PREFIX}/auth/web`;

/**
 * Secure everywhere except NODE_ENV=test and, outside production, a request from an http://localhost origin
 * (the dev server and the local stack), where a Secure cookie would not be stored.
 */
export function cookieIsSecure(env: Pick<Env, 'NODE_ENV'>, origin: string | undefined): boolean {
  if (env.NODE_ENV === 'test') return false;
  if (env.NODE_ENV === 'production' || !origin) return true;
  try {
    const u = new URL(origin);
    return !(u.protocol === 'http:' && u.hostname === 'localhost');
  } catch {
    return true;
  }
}
