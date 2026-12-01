import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';

/** Runs after JwtGuard: 30 notification writes/min per staff user (device tokens, alert seen marks). */
@Injectable()
export class StaffNotificationWriteThrottleGuard implements CanActivate {
  constructor(private readonly limiter: RateLimiter) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const user = ctx.switchToHttp().getRequest<{ user?: AccessClaims }>().user;
    if (!user) throw apiError(401, 'unauthorized', 'Authentication required');
    if (await this.limiter.hit(`notify:write:user:${user.sub}`, 30, 60_000)) throw rateLimited('Too many requests');
    return true;
  }
}
