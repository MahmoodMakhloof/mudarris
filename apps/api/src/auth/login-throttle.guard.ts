import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { ThrottlerStorage } from '@nestjs/throttler';
import { Inject } from '@nestjs/common';
import { apiError } from '../common/api-error';

const WINDOW_MS = 60_000;
const IP_LIMIT = 10;
const EMAIL_LIMIT = 5;

/** Login limits: 10/min per IP and 5/min per normalised email (Redis-backed throttler storage). */
@Injectable()
export class LoginThrottleGuard implements CanActivate {
  constructor(@Inject(ThrottlerStorage) private readonly storage: ThrottlerStorage) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<{ ip?: string; body?: { email?: unknown } }>();
    const ip = await this.storage.increment(`login:ip:${req.ip ?? 'unknown'}`, WINDOW_MS, IP_LIMIT, 0, 'login-ip');
    const raw = req.body?.email;
    const email = typeof raw === 'string' ? raw.trim().toLowerCase() : undefined;
    const em = email
      ? await this.storage.increment(`login:email:${email}`, WINDOW_MS, EMAIL_LIMIT, 0, 'login-email')
      : undefined;
    if (ip.isBlocked || em?.isBlocked) throw apiError(429, 'rate_limited', 'Too many login attempts');
    return true;
  }
}
