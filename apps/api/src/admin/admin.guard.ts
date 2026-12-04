import { createHash, timingSafeEqual } from 'node:crypto';
import { CanActivate, ExecutionContext, Inject, Injectable } from '@nestjs/common';
import { apiError } from '../common/api-error';
import { ENV, type Env } from '../config/env.module';

/** Constant-time string compare that tolerates different lengths (both sides are hashed to 32 bytes first). */
export function safeEqual(a: string, b: string): boolean {
  const ha = createHash('sha256').update(a).digest();
  const hb = createHash('sha256').update(b).digest();
  return timingSafeEqual(ha, hb);
}

/**
 * Platform-admin auth for `/admin/*`: `Authorization: Bearer <ADMIN_API_TOKEN>`. Routes carry `@Public()` so the
 * staff JWT guard steps aside; this guard is then the only gate. FAILS CLOSED: with ADMIN_API_TOKEN unset (or
 * empty) every admin route is 401, never open. TOTP is deferred to the admin-web phase.
 */
@Injectable()
export class AdminGuard implements CanActivate {
  private readonly token: string | null;

  constructor(@Inject(ENV) env: Pick<Env, 'ADMIN_API_TOKEN'>) {
    this.token = env.ADMIN_API_TOKEN ? env.ADMIN_API_TOKEN : null;
  }

  canActivate(ctx: ExecutionContext): boolean {
    const header = ctx.switchToHttp().getRequest<{ headers: Record<string, unknown> }>().headers['authorization'];
    const presented = typeof header === 'string' ? /^Bearer (.+)$/.exec(header)?.[1] : undefined;
    // Always run the comparison so the unset/missing paths cost the same as a wrong token.
    const ok = safeEqual(presented ?? '', this.token ?? '');
    if (!this.token || !presented || !ok) throw apiError(401, 'unauthorized', 'Admin authentication required');
    return true;
  }
}
