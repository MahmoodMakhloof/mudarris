import { describe, expect, it } from 'vitest';
import { resolveHeaders } from './resolve-headers';

const CF = 'https://challenges.cloudflare.com';

function directive(csp: string, name: string): string {
  return csp.split(';').map((d) => d.trim()).find((d) => d.startsWith(`${name} `)) ?? '';
}

describe('securityHeaders()', () => {
  it('/reset-password: no-referrer, no-store, and a CSP without Turnstile', () => {
    const h = resolveHeaders('/reset-password');
    expect(h['Referrer-Policy']).toBe('no-referrer');
    expect(h['Cache-Control']).toBe('no-store');
    expect(h['Content-Security-Policy']).toBeDefined();
    expect(h['Content-Security-Policy']).not.toContain('challenges.cloudflare.com');
  });

  it('/:slug/register and /signup allow the Cloudflare origin in script-src and frame-src', () => {
    for (const path of ['/ahmed/register', '/signup']) {
      const csp = resolveHeaders(path)['Content-Security-Policy'];
      expect(directive(csp, 'script-src')).toContain(CF);
      expect(directive(csp, 'frame-src')).toContain(CF);
      expect(directive(csp, 'connect-src')).not.toContain(CF);
    }
  });

  it('pages without Turnstile have frame-src none and no Cloudflare origin', () => {
    for (const path of ['/', '/ahmed', '/login', '/pricing', '/dashboard']) {
      const csp = resolveHeaders(path)['Content-Security-Policy'];
      expect(directive(csp, 'frame-src')).toBe("frame-src 'none'");
      expect(csp).not.toContain(CF);
    }
  });

  it('/admin/* and /dashboard/* are noindex and no-store', () => {
    for (const path of ['/admin/tenants/x', '/admin', '/dashboard', '/dashboard/page/edit']) {
      const h = resolveHeaders(path);
      expect(h['X-Robots-Tag']).toBe('noindex, nofollow');
      expect(h['Cache-Control']).toBe('no-store');
    }
    expect(resolveHeaders('/ahmed')['X-Robots-Tag']).toBeUndefined();
    expect(resolveHeaders('/ahmed')['Cache-Control']).toBeUndefined();
  });

  it('every route carries the baseline headers and frame-ancestors none', () => {
    const paths = ['/', '/healthz', '/signup', '/ahmed', '/ahmed/register', '/reset-password', '/parent', '/admin/tenants/x', '/dashboard/x/y'];
    for (const path of paths) {
      const h = resolveHeaders(path);
      expect(directive(h['Content-Security-Policy'], 'frame-ancestors')).toBe("frame-ancestors 'none'");
      expect(directive(h['Content-Security-Policy'], 'default-src')).toBe("default-src 'self'");
      expect(directive(h['Content-Security-Policy'], 'object-src')).toBe("object-src 'none'");
      expect(h['X-Content-Type-Options']).toBe('nosniff');
      expect(h['Strict-Transport-Security']).toBe('max-age=31536000; includeSubDomains');
      expect(h['Permissions-Policy']).toBe('camera=(), microphone=(), geolocation=()');
      expect(h['Referrer-Policy']).toBe(['/reset-password', '/parent'].includes(path) ? 'no-referrer' : 'strict-origin-when-cross-origin');
    }
  });

  it('the baseline CSP is exactly the Global Constraints string', () => {
    expect(resolveHeaders('/')['Content-Security-Policy']).toBe(
      "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'",
    );
  });
});
