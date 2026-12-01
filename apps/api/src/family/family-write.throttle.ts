import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { apiError } from '../common/api-error';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';
import type { FamilyContext } from './family-auth.guard';

/** 30 family writes/min per device (push token, preferences, seen), on top of the shared 120/min budget. Runs after FamilyAuthGuard. */
@Injectable()
export class FamilyWriteThrottleGuard implements CanActivate {
  constructor(private readonly limiter: RateLimiter) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<{ family?: FamilyContext }>();
    // Fail closed if ever ordered before the auth guard.
    if (!req.family) throw apiError(401, 'unauthorized', 'Invalid device token');
    if (await this.limiter.hit(`family:write:${req.family.deviceId}`, 30, 60_000)) throw rateLimited('Too many requests');
    return true;
  }
}
