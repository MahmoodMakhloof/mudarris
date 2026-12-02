import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';
import { emailKey } from './login-throttle.guard';

const FIFTEEN_MIN = 15 * 60_000;
const HOUR = 60 * 60_000;
/** One message for every reset 429, so the response never says which limit (IP or email) was hit. */
const MESSAGE = 'Too many password reset attempts';

type Req = { ip?: string; body?: { email?: unknown } };

/** POST /auth/password-reset/request: 5 per 15 min per IP, then 3 per hour per email hash (never the raw email). */
@Injectable()
export class PasswordResetRequestThrottleGuard implements CanActivate {
  constructor(private readonly limiter: RateLimiter) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<Req>();
    // A blocked IP must not keep burning a victim's per-email budget.
    if (await this.limiter.hit(`pwreset:ip:${req.ip ?? 'unknown'}`, 5, FIFTEEN_MIN)) throw rateLimited(MESSAGE);
    const raw = req.body?.email;
    if (typeof raw === 'string' && (await this.limiter.hit(`pwreset:email:${emailKey(raw)}`, 3, HOUR))) {
      throw rateLimited(MESSAGE);
    }
    return true;
  }
}

/** POST /auth/password-reset/confirm: 10 per 15 min per IP. */
@Injectable()
export class PasswordResetConfirmThrottleGuard implements CanActivate {
  constructor(private readonly limiter: RateLimiter) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<Req>();
    if (await this.limiter.hit(`pwreset-confirm:ip:${req.ip ?? 'unknown'}`, 10, FIFTEEN_MIN)) throw rateLimited(MESSAGE);
    return true;
  }
}
