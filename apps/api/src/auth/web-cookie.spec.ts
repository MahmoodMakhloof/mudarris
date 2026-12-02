import { REFRESH_TTL_MS } from './tokens';
import { clearCookieHeader, cookieIsSecure, parseCookies, refreshCookieHeader, webCookiePath } from './web-cookie';

describe('parseCookies', () => {
  it('parses a Cookie header into name -> value', () => {
    expect(parseCookies('a=1; mdr_rt=abc_-9; theme=dark')).toEqual({ a: '1', mdr_rt: 'abc_-9', theme: 'dark' });
  });

  it('handles missing, empty and odd headers without throwing', () => {
    expect(parseCookies(undefined)).toEqual({});
    expect(parseCookies('')).toEqual({});
    expect(parseCookies(';;  ; =x; novalue; a=')).toEqual({ a: '' });
    expect(parseCookies('a=%E0%A4%A')).toEqual({ a: '%E0%A4%A' });
  });

  it('keeps the first of duplicate names, trims, and strips quotes', () => {
    expect(parseCookies(' mdr_rt = first ; mdr_rt=second')).toEqual({ mdr_rt: 'first' });
    expect(parseCookies('a="q%20v"')).toEqual({ a: 'q v' });
  });

  it('never lets a cookie name reach Object.prototype', () => {
    const c = parseCookies('__proto__=x; constructor=y');
    expect(Object.getPrototypeOf(c)).toBeNull();
    expect(c.constructor).toBe('y');
    expect(({} as Record<string, unknown>).x).toBeUndefined();
  });
});

describe('cookie headers', () => {
  it('refresh cookie: HttpOnly, SameSite=Strict, path-scoped, 60 days', () => {
    expect(REFRESH_TTL_MS / 1000).toBe(5184000);
    expect(refreshCookieHeader('mdr_rt', 'tok', { path: '/api/auth/web', secure: true, maxAgeSeconds: 5184000 })).toBe(
      'mdr_rt=tok; Max-Age=5184000; Path=/api/auth/web; HttpOnly; Secure; SameSite=Strict',
    );
    expect(refreshCookieHeader('mdr_rt', 'tok', { path: '/auth/web', secure: false, maxAgeSeconds: 10 })).toBe(
      'mdr_rt=tok; Max-Age=10; Path=/auth/web; HttpOnly; SameSite=Strict',
    );
  });

  it('clear cookie: empty value, Max-Age=0, same path and flags', () => {
    expect(clearCookieHeader('mdr_rt', { path: '/api/auth/web', secure: true })).toBe(
      'mdr_rt=; Max-Age=0; Path=/api/auth/web; HttpOnly; Secure; SameSite=Strict',
    );
  });

  it('refuses values that could inject attributes', () => {
    for (const v of ['a;b', 'a b', 'a\r\nSet-Cookie: x=1', 'a,b', '']) {
      expect(() => refreshCookieHeader('mdr_rt', v, { path: '/p', secure: true, maxAgeSeconds: 1 })).toThrow();
    }
  });

  it('builds the path from WEB_COOKIE_PATH_PREFIX', () => {
    expect(webCookiePath({ WEB_COOKIE_PATH_PREFIX: '/api' })).toBe('/api/auth/web');
    expect(webCookiePath({ WEB_COOKIE_PATH_PREFIX: '' })).toBe('/auth/web');
  });
});

describe('cookieIsSecure', () => {
  it('drops Secure in NODE_ENV=test', () => {
    expect(cookieIsSecure({ NODE_ENV: 'test' }, undefined)).toBe(false);
    expect(cookieIsSecure({ NODE_ENV: 'test' }, 'https://mudarris.online')).toBe(false);
  });

  it('drops Secure for an http://localhost origin outside production only', () => {
    expect(cookieIsSecure({ NODE_ENV: 'development' }, 'http://localhost:3001')).toBe(false);
    expect(cookieIsSecure({ NODE_ENV: undefined }, 'http://localhost')).toBe(false);
    expect(cookieIsSecure({ NODE_ENV: 'production' }, 'http://localhost:3001')).toBe(true);
  });

  it('keeps Secure everywhere else', () => {
    expect(cookieIsSecure({ NODE_ENV: 'production' }, undefined)).toBe(true);
    expect(cookieIsSecure({ NODE_ENV: 'development' }, undefined)).toBe(true);
    expect(cookieIsSecure({ NODE_ENV: 'development' }, 'https://localhost:3001')).toBe(true);
    expect(cookieIsSecure({ NODE_ENV: 'development' }, 'http://localhost.evil.example')).toBe(true);
    expect(cookieIsSecure({ NODE_ENV: 'development' }, 'http://127.0.0.1:3001')).toBe(true);
    expect(cookieIsSecure({ NODE_ENV: 'development' }, 'not a url')).toBe(true);
  });
});
