import { CanActivate, ExecutionContext, Inject, Injectable } from '@nestjs/common';
import { ThrottlerStorage } from '@nestjs/throttler';
import { apiError } from '../common/api-error';

/** 10 redeem attempts/min per IP, counting successes and failures alike. */
@Injectable()
export class RedeemThrottleGuard implements CanActivate {
  constructor(@Inject(ThrottlerStorage) private readonly storage: ThrottlerStorage) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<{ ip?: string }>();
    const r = await this.storage.increment(`redeem:ip:${req.ip ?? 'unknown'}`, 60_000, 10, 0, 'redeem-ip');
    if (r.isBlocked) throw apiError(429, 'rate_limited', 'Too many attempts');
    return true;
  }
}
