import { Inject, Injectable } from '@nestjs/common';
import { ThrottlerStorage } from '@nestjs/throttler';
import { apiError } from '../common/api-error';

/**
 * Fixed-window counters on the shared (Redis-backed) throttler storage, for the
 * routes that need tighter or differently-keyed limits than the global one.
 */
@Injectable()
export class RateLimiter {
  constructor(@Inject(ThrottlerStorage) private readonly storage: ThrottlerStorage) {}

  /** Counts one hit on `key`; true when that pushes it over `limit` within `windowMs`. */
  async hit(key: string, limit: number, windowMs: number): Promise<boolean> {
    const r = await this.storage.increment(key, windowMs, limit, 0, key.split(':')[0]);
    return r.isBlocked;
  }
}

export const rateLimited = (message: string) => apiError(429, 'rate_limited', message);
