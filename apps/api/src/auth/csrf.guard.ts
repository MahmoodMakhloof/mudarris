import { createHash, timingSafeEqual } from 'node:crypto';
import { CanActivate, ExecutionContext, Inject, Injectable } from '@nestjs/common';
import { apiError } from '../common/api-error';
import { ENV, type Env } from '../config/env.module';

export const CSRF_HEADER = 'x-mudarris-csrf';

/** Constant-time string equality (hashing first makes unequal lengths safe to compare too). */
const safeEqual = (a: string, b: string) =>
  timingSafeEqual(createHash('sha256').update(a).digest(), createHash('sha256').update(b).digest());

/**
 * CSRF check for the cookie-authenticated web routes: the custom header `x-mudarris-csrf: 1` (a cross-site
 * form cannot send it, and a cross-origin fetch with it needs a CORS preflight the API never grants) and,
 * when the browser sends `Origin`, an exact match with APP_WEB_URL's origin or one of WEB_DEV_ORIGINS.
 * Anything else is 403 csrf_failed. Runs before any throttle guard, so a forged request burns no budget.
 */
@Injectable()
export class CsrfGuard implements CanActivate {
  private readonly origins: string[];

  constructor(@Inject(ENV) env: Pick<Env, 'APP_WEB_URL' | 'WEB_DEV_ORIGINS'>) {
    this.origins = [new URL(env.APP_WEB_URL).origin, ...env.WEB_DEV_ORIGINS];
  }

  canActivate(ctx: ExecutionContext): boolean {
    const { headers } = ctx.switchToHttp().getRequest<{ headers: Record<string, string | string[] | undefined> }>();
    const token = headers[CSRF_HEADER];
    if (typeof token !== 'string' || !safeEqual(token, '1')) throw apiError(403, 'csrf_failed', 'CSRF check failed');
    const origin = headers.origin;
    if (origin !== undefined) {
      // Check every entry (no early exit), so timing does not tell which origin was close.
      const ok = typeof origin === 'string' && this.origins.map((o) => safeEqual(origin, o)).includes(true);
      if (!ok) throw apiError(403, 'csrf_failed', 'CSRF check failed');
    }
    return true;
  }
}
