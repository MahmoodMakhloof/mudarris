import { Inject, Injectable, Logger, OnModuleDestroy, Optional } from '@nestjs/common';
import Redis from 'ioredis';
import { ENV, Env } from '../../config/env.module';
import { syncChannel } from './redis-sync-notifier';

export type NudgeListener = (seq: number) => void;

/** The subset of ioredis the hub uses; overridable in unit tests. */
export interface SyncSubscriber {
  subscribe(channel: string): Promise<unknown>;
  unsubscribe(channel: string): Promise<unknown>;
  on(event: 'message', cb: (channel: string, message: string) => void): unknown;
  on(event: 'error', cb: (e: Error) => void): unknown;
  quit(): Promise<unknown>;
  disconnect(): void;
}
export const SYNC_SUBSCRIBER = Symbol('SYNC_SUBSCRIBER');

interface Entry {
  listeners: Set<NudgeListener>;
  /** Settles when Redis confirms SUBSCRIBE; every joiner awaits it. */
  ready: Promise<unknown>;
}

/** One Redis subscriber connection per process, fanning tenant nudges out to in-process listeners. */
@Injectable()
export class SyncHub implements OnModuleDestroy {
  private readonly log = new Logger(SyncHub.name);
  private readonly sub: SyncSubscriber;
  private readonly channels = new Map<string, Entry>();

  constructor(@Inject(ENV) env: Env, @Optional() @Inject(SYNC_SUBSCRIBER) sub?: SyncSubscriber) {
    this.sub = sub ?? new Redis(env.REDIS_URL);
    this.sub.on('error', (e) => this.log.warn(`subscriber error: ${e.message}`));
    this.sub.on('message', (channel, message) => {
      const entry = this.channels.get(channel);
      if (!entry) return;
      const seq = Number(message);
      if (!Number.isFinite(seq)) return;
      for (const l of entry.listeners) l(seq);
    });
  }

  /** Number of tenant channels with at least one listener (for tests/diagnostics). */
  activeChannels(): number {
    return this.channels.size;
  }

  /** Resolves once Redis confirms the subscription; rejects (leaving no state behind) if it fails. */
  async subscribe(tenantId: string, listener: NudgeListener): Promise<() => void> {
    const channel = syncChannel(tenantId);
    let entry = this.channels.get(channel);
    if (!entry) {
      const created: Entry = { listeners: new Set(), ready: Promise.resolve() };
      created.ready = this.sub.subscribe(channel).catch((e: unknown) => {
        // A failed first SUBSCRIBE must not poison the channel for later joiners.
        if (this.channels.get(channel) === created) this.channels.delete(channel);
        throw e;
      });
      this.channels.set(channel, created);
      entry = created;
    }
    entry.listeners.add(listener);
    try {
      await entry.ready;
    } catch (e) {
      entry.listeners.delete(listener);
      throw e;
    }
    return () => {
      entry.listeners.delete(listener);
      if (entry.listeners.size === 0 && this.channels.get(channel) === entry) {
        this.channels.delete(channel);
        this.sub.unsubscribe(channel).catch(() => undefined);
      }
    };
  }

  async onModuleDestroy() {
    this.channels.clear();
    await this.sub.quit().catch(() => this.sub.disconnect());
  }
}
