import { ThrottlerStorage } from '@nestjs/throttler';
import type { ThrottlerStorageRecord } from '@nestjs/throttler/dist/throttler-storage-record.interface';
import type Redis from 'ioredis';

// Atomic fixed-window counter: INCR, set the TTL on first hit, return hits + remaining ms.
const SCRIPT = `
local hits = redis.call('INCR', KEYS[1])
if hits == 1 then redis.call('PEXPIRE', KEYS[1], ARGV[1]) end
return { hits, redis.call('PTTL', KEYS[1]) }
`;

export class RedisThrottlerStorage implements ThrottlerStorage {
  constructor(
    private readonly redis: Redis,
    private readonly prefix: string,
  ) {}

  async increment(key: string, ttl: number, limit: number): Promise<ThrottlerStorageRecord> {
    const [hits, pttl] = (await this.redis.eval(SCRIPT, 1, `${this.prefix}:${key}`, ttl)) as [number, number];
    const timeToExpire = Math.max(pttl, 0);
    return { totalHits: hits, timeToExpire, isBlocked: hits > limit, timeToBlockExpire: hits > limit ? timeToExpire : 0 };
  }

  /** Current hit count of a window without counting a hit (0 when absent or expired). */
  async peek(key: string): Promise<number> {
    return Number((await this.redis.get(`${this.prefix}:${key}`)) ?? 0);
  }
}
