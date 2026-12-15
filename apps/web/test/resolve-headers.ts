// Test helper: resolves the headers Next applies to a path, the way Next does it —
// every matching `source` (path-to-regexp, Next's bundled copy) in order, later keys override earlier ones.
import { pathToRegexp } from 'next/dist/compiled/path-to-regexp';
import { securityHeaders } from '../src/lib/security-headers';

export function resolveHeaders(path: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const rule of securityHeaders()) {
    if (!pathToRegexp(rule.source, [], { strict: true, sensitive: false, delimiter: '/' }).test(path)) continue;
    for (const { key, value } of rule.headers) out[key] = value;
  }
  return out;
}
