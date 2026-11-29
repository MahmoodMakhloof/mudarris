import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { apiError } from '../common/api-error';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';
import type { AccessClaims } from './tokens';

/** Runs after JwtGuard: 5 change-password attempts per minute per user (no online password guessing). */
@Injectable()
export class ChangePasswordThrottleGuard implements CanActivate {
  constructor(private readonly limiter: RateLimiter) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const user = ctx.switchToHttp().getRequest<{ user?: AccessClaims }>().user;
    if (!user) throw apiError(401, 'unauthorized', 'Authentication required');
    if (await this.limiter.hit(`change-password:user:${user.sub}`, 5, 60_000)) {
      throw rateLimited('Too many password change attempts');
    }
    return true;
  }
}
