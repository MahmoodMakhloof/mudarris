import { Inject, Injectable, Logger, type OnApplicationBootstrap, type OnApplicationShutdown, type OnModuleDestroy } from '@nestjs/common';
import { CLOCK, type Clock } from '../common/clock';
import { IntervalRunner } from '../common/interval-runner';
import { ENV, type Env } from '../config/env.module';
import { PUSH_BATCH, PushWorker } from './push-worker';

const BOOT_DELAY_MS = 5_000;
/** Batches per tick at most (a full batch means more may be due). */
const MAX_LOOPS = 10;

/**
 * Runs the push worker in-process when PUSH_WORKER_ENABLED, every PUSH_WORKER_INTERVAL_MS (see
 * IntervalRunner: no overlap within a process, unref'd timers, drained on shutdown). Several API
 * processes may run it at once: claims are SKIP LOCKED + leased and acks are fenced.
 */
@Injectable()
export class PushScheduler implements OnApplicationBootstrap, OnModuleDestroy, OnApplicationShutdown {
  private readonly logger = new Logger(PushScheduler.name);
  private readonly runner: IntervalRunner;

  constructor(
    @Inject(ENV) env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    private readonly worker: PushWorker,
  ) {
    this.runner = new IntervalRunner({
      name: 'push worker',
      enabled: env.PUSH_WORKER_ENABLED,
      intervalMs: env.PUSH_WORKER_INTERVAL_MS,
      bootDelayMs: BOOT_DELAY_MS,
      run: async (signal) => {
        await this.tick(signal);
      },
      logger: this.logger,
    });
  }

  onApplicationBootstrap(): void {
    this.runner.start();
  }

  /**
   * One tick: runOnce while a full batch was claimed, at most 10 times. Returns the number of runs.
   * I3: stops after the current batch once `signal` aborts (shutdown started), so a backlog never
   * keeps the process (and the DB pool) alive through up to 10 more batches.
   */
  async tick(signal?: AbortSignal): Promise<number> {
    let loops = 0;
    while (loops < MAX_LOOPS && !signal?.aborted) {
      loops++;
      const r = await this.worker.runOnce(new Date(this.clock()), { limit: PUSH_BATCH });
      if (r.dead > 0 || r.failed > 0) {
        this.logger.log(`push: ${r.claimed} claimed, ${r.sent} sent, ${r.retried} retried, ${r.dead} dead, ${r.failed} failed, ${r.expired} expired, ${r.skipped} skipped`);
      }
      if (r.claimed < PUSH_BATCH || signal?.aborted) break;
    }
    return loops;
  }

  /** Runs before any OnApplicationShutdown hook (the DB pool closes there): stop and drain. */
  async onModuleDestroy(): Promise<void> {
    await this.runner.stopAndDrain();
  }

  onApplicationShutdown(): Promise<void> {
    return this.runner.stopAndDrain();
  }
}
