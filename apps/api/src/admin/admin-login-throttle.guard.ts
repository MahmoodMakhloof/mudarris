import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { emailKey } from '../auth/login-throttle.guard';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';

const WINDOW_MS = 10 * 60_000;
const LIMIT = 5;

/** Admin login: 5 attempts per 10 min per IP and per normalised email (sha256, never the raw address). */
@Injectable()
export class AdminLoginThrottleGuard implements CanActivate {
  constructor(private readonly limiter: RateLimiter) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<{ ip?: string; body?: { email?: unknown } }>();
    // A blocked IP must not keep burning an admin's per-email budget.
    if (await this.limiter.hit(`admin-login:ip:${req.ip ?? 'unknown'}`, LIMIT, WINDOW_MS)) {
      throw rateLimited('Too many login attempts');
    }
    const raw = req.body?.email;
    if (typeof raw === 'string' && (await this.limiter.hit(`admin-login:email:${emailKey(raw)}`, LIMIT, WINDOW_MS))) {
      throw rateLimited('Too many login attempts');
    }
    return true;
  }
}
