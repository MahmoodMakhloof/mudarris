import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { apiError } from '../common/api-error';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';
import type { FamilyContext } from './family-auth.guard';

/** 120 family reads/min per device, across all family routes. Runs after FamilyAuthGuard. */
@Injectable()
export class FamilyReadThrottleGuard implements CanActivate {
  constructor(private readonly limiter: RateLimiter) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<{ family?: FamilyContext }>();
    // Fail closed if ever ordered before the auth guard.
    if (!req.family) throw apiError(401, 'unauthorized', 'Invalid device token');
    if (await this.limiter.hit(`family:dev:${req.family.deviceId}`, 120, 60_000)) throw rateLimited('Too many requests');
    return true;
  }
}
