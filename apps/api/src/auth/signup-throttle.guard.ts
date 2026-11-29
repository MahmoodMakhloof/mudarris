import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';

/** Signup (argon2 hash + tenant creation) is expensive and unauthenticated: 5 per 10 minutes per IP. */
@Injectable()
export class SignupThrottleGuard implements CanActivate {
  constructor(private readonly limiter: RateLimiter) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<{ ip?: string }>();
    if (await this.limiter.hit(`signup:ip:${req.ip ?? 'unknown'}`, 5, 10 * 60_000)) {
      throw rateLimited('Too many signups');
    }
    return true;
  }
}
