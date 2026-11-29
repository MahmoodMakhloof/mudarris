import { createHash } from 'node:crypto';
import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';

const WINDOW_MS = 60_000;
const IP_LIMIT = 10;
const EMAIL_LIMIT = 5;

/** Redis keys never hold raw (attacker-chosen, PII) emails: a sha256 of the normalised, length-capped value. */
export const emailKey = (raw: string) =>
  createHash('sha256').update(raw.trim().toLowerCase().slice(0, 320)).digest('hex');

/** Login limits: 10/min per IP and 5/min per normalised email. */
@Injectable()
export class LoginThrottleGuard implements CanActivate {
  constructor(private readonly limiter: RateLimiter) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<{ ip?: string; body?: { email?: unknown } }>();
    // A blocked IP must not keep burning a victim's per-email budget.
    if (await this.limiter.hit(`login:ip:${req.ip ?? 'unknown'}`, IP_LIMIT, WINDOW_MS)) {
      throw rateLimited('Too many login attempts');
    }
    const raw = req.body?.email;
    if (typeof raw === 'string' && (await this.limiter.hit(`login:email:${emailKey(raw)}`, EMAIL_LIMIT, WINDOW_MS))) {
      throw rateLimited('Too many login attempts');
    }
    return true;
  }
}
