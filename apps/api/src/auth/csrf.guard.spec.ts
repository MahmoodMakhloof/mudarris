import type { ExecutionContext } from '@nestjs/common';
import { HttpException } from '@nestjs/common';
import { CsrfGuard } from './csrf.guard';

const ctx = (headers: Record<string, string | string[] | undefined>) =>
  ({ switchToHttp: () => ({ getRequest: () => ({ headers }) }) }) as unknown as ExecutionContext;

const code = (fn: () => unknown): [number, string] | 'passed' => {
  try {
    fn();
    return 'passed';
  } catch (e) {
    const h = e as HttpException;
    return [h.getStatus(), (h.getResponse() as { code: string }).code];
  }
};

describe('CsrfGuard', () => {
  const guard = new CsrfGuard({ APP_WEB_URL: 'https://mudarris.online', WEB_DEV_ORIGINS: ['http://localhost:3001'] });

  it('passes with the header and no Origin, or an allowed Origin', () => {
    expect(code(() => guard.canActivate(ctx({ 'x-mudarris-csrf': '1' })))).toBe('passed');
    expect(code(() => guard.canActivate(ctx({ 'x-mudarris-csrf': '1', origin: 'https://mudarris.online' })))).toBe('passed');
    expect(code(() => guard.canActivate(ctx({ 'x-mudarris-csrf': '1', origin: 'http://localhost:3001' })))).toBe('passed');
  });

  it('403 csrf_failed without the exact header', () => {
    for (const v of [undefined, '', '0', '1 ', 'true', ['1', '1']]) {
      expect(code(() => guard.canActivate(ctx({ 'x-mudarris-csrf': v })))).toEqual([403, 'csrf_failed']);
    }
  });

  it('403 csrf_failed for any other Origin', () => {
    for (const origin of ['https://evil.example', 'null', '', 'http://mudarris.online', 'https://mudarris.online/', 'https://mudarris.online.evil.example']) {
      expect(code(() => guard.canActivate(ctx({ 'x-mudarris-csrf': '1', origin })))).toEqual([403, 'csrf_failed']);
    }
  });

  it('compares with the APP_WEB_URL origin (a path on APP_WEB_URL is ignored)', () => {
    const g = new CsrfGuard({ APP_WEB_URL: 'https://mudarris.online/app', WEB_DEV_ORIGINS: [] });
    expect(code(() => g.canActivate(ctx({ 'x-mudarris-csrf': '1', origin: 'https://mudarris.online' })))).toBe('passed');
    expect(code(() => g.canActivate(ctx({ 'x-mudarris-csrf': '1', origin: 'http://localhost:3001' })))).toEqual([403, 'csrf_failed']);
  });
});
