import type { ExecutionContext } from '@nestjs/common';
import { AdminGuard, safeEqual } from './admin.guard';

const TOKEN = 'a'.repeat(40);
const ctx = (authorization?: string): ExecutionContext =>
  ({ switchToHttp: () => ({ getRequest: () => ({ headers: authorization === undefined ? {} : { authorization } }) }) }) as unknown as ExecutionContext;
const run = (g: AdminGuard, h?: string) => { try { return g.canActivate(ctx(h)); } catch (e) { return (e as { getStatus(): number }).getStatus(); } };

describe('AdminGuard', () => {
  const g = new AdminGuard({ ADMIN_API_TOKEN: TOKEN });
  it('accepts exactly the configured bearer token', () => expect(run(g, `Bearer ${TOKEN}`)).toBe(true));
  it('rejects a missing header', () => expect(run(g)).toBe(401));
  it('rejects a non-Bearer scheme', () => expect(run(g, `Basic ${TOKEN}`)).toBe(401));
  it('rejects a wrong token of the same length', () => expect(run(g, `Bearer ${'b'.repeat(40)}`)).toBe(401));
  it('rejects shorter and longer tokens without throwing a non-401 error (length-mismatch path)', () => {
    expect(run(g, 'Bearer short')).toBe(401);
    expect(run(g, `Bearer ${TOKEN}x`)).toBe(401);
    expect(run(g, `Bearer ${TOKEN.slice(0, -1)}`)).toBe(401);
    expect(run(g, 'Bearer ')).toBe(401);
  });
  it('fails closed: with ADMIN_API_TOKEN unset (or empty) every request is 401, even an empty bearer', () => {
    for (const env of [{ ADMIN_API_TOKEN: undefined }, { ADMIN_API_TOKEN: '' }]) {
      const open = new AdminGuard(env);
      expect(run(open, 'Bearer ')).toBe(401);
      expect(run(open, 'Bearer anything')).toBe(401);
      expect(run(open)).toBe(401);
    }
  });
  it('safeEqual handles different lengths', () => {
    expect(safeEqual('a', 'abc')).toBe(false);
    expect(safeEqual('abc', 'abc')).toBe(true);
  });
});
