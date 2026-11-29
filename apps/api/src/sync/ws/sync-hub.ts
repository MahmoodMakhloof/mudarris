import { Inject, Injectable, Logger, OnModuleDestroy } from '@nestjs/common';
import Redis from 'ioredis';
import { ENV, Env } from '../../config/env.module';
import { syncChannel } from './redis-sync-notifier';

export type NudgeListener = (seq: number) => void;

/** One Redis subscriber connection per process, fanning tenant nudges out to in-process listeners. */
@Injectable()
export class SyncHub implements OnModuleDestroy {
  private readonly log = new Logger(SyncHub.name);
  private readonly sub: Redis;
  private readonly listeners = new Map<string, Set<NudgeListener>>();

  constructor(@Inject(ENV) env: Env) {
    this.sub = new Redis(env.REDIS_URL);
    this.sub.on('error', (e) => this.log.warn(`subscriber error: ${e.message}`));
    this.sub.on('message', (channel, message) => {
      const set = this.listeners.get(channel);
      if (!set) return;
      const seq = Number(message);
      if (!Number.isFinite(seq)) return;
      for (const l of set) l(seq);
    });
  }

  /** Resolves once Redis confirms the subscription. Returns the unsubscribe function. */
  async subscribe(tenantId: string, listener: NudgeListener): Promise<() => void> {
    const channel = syncChannel(tenantId);
    let set = this.listeners.get(channel);
    const fresh = !set;
    if (!set) this.listeners.set(channel, (set = new Set()));
    set.add(listener);
    if (fresh) await this.sub.subscribe(channel);
    return () => {
      const s = this.listeners.get(channel);
      if (!s) return;
      s.delete(listener);
      if (s.size === 0) {
        this.listeners.delete(channel);
        this.sub.unsubscribe(channel).catch(() => undefined);
      }
    };
  }

  async onModuleDestroy() {
    this.listeners.clear();
    await this.sub.quit().catch(() => this.sub.disconnect());
  }
}
