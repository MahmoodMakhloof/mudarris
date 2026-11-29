import { Inject, Injectable, Logger } from '@nestjs/common';
import type Redis from 'ioredis';
import { REDIS } from '../../redis/redis.module';
import type { SyncNotifier } from '../sync-notifier';

export const syncChannel = (tenantId: string) => `sync:tenant:${tenantId}`;

/** Publishes "tenant changed" nudges. Fire-and-forget: a lost nudge only delays (clients also poll on reconnect). */
@Injectable()
export class RedisSyncNotifier implements SyncNotifier {
  private readonly log = new Logger(RedisSyncNotifier.name);
  constructor(@Inject(REDIS) private readonly redis: Redis) {}

  changed(tenantId: string, seq: number): void {
    // The caller's try/catch cannot see an async rejection, so handle it here.
    this.redis.publish(syncChannel(tenantId), String(seq)).catch((e: unknown) => {
      this.log.warn(`nudge publish failed for tenant ${tenantId}: ${e instanceof Error ? e.message : String(e)}`);
    });
  }
}
