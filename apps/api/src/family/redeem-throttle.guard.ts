import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';

/** 10 redeem attempts/min per IP, counting successes and failures alike. */
@Injectable()
export class RedeemThrottleGuard implements CanActivate {
  constructor(private readonly limiter: RateLimiter) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<{ ip?: string }>();
    if (await this.limiter.hit(`redeem:ip:${req.ip ?? 'unknown'}`, 10, 60_000)) throw rateLimited('Too many attempts');
    return true;
  }
}
