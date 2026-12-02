import { Inject, Injectable, Logger, type OnApplicationBootstrap, type OnApplicationShutdown, type OnModuleDestroy } from '@nestjs/common';
import { CLOCK, type Clock } from '../common/clock';
import { IntervalRunner } from '../common/interval-runner';
import { ENV, type Env } from '../config/env.module';
import { DailySummaryJob } from './daily-summary.job';

/** First run after boot (or after one interval, if shorter). */
const BOOT_DELAY_MS = 60_000;

/**
 * Runs the daily summary job in-process when SUMMARY_JOB_ENABLED: once shortly after boot, then
 * every SUMMARY_JOB_INTERVAL_MS (see IntervalRunner: no overlap within a process, unref'd timers,
 * drained on shutdown before the database pool closes). Several API processes may run it at once:
 * the per-tenant unique dedupe key makes that safe, only wasted work.
 */
@Injectable()
export class DailySummaryScheduler implements OnApplicationBootstrap, OnModuleDestroy, OnApplicationShutdown {
  private readonly logger = new Logger(DailySummaryScheduler.name);
  private readonly runner: IntervalRunner;

  constructor(
    @Inject(ENV) env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    private readonly job: DailySummaryJob,
  ) {
    this.runner = new IntervalRunner({
      name: 'daily summary job',
      enabled: env.SUMMARY_JOB_ENABLED,
      intervalMs: env.SUMMARY_JOB_INTERVAL_MS,
      bootDelayMs: BOOT_DELAY_MS,
      run: () => this.runOnce(),
      logger: this.logger,
    });
  }

  onApplicationBootstrap(): void {
    this.runner.start();
  }

  private async runOnce(): Promise<void> {
    const r = await this.job.runOnce(new Date(this.clock()));
    if (r.sent > 0 || r.failed.length > 0) {
      this.logger.log(`daily summary: ${r.tenants} tenants, ${r.sent} notifications, ${r.failed.length} failed`);
    }
  }

  /** Runs before any OnApplicationShutdown hook (the DB pool closes there): stop and drain. */
  async onModuleDestroy(): Promise<void> {
    await this.runner.stopAndDrain();
  }

  onApplicationShutdown(): Promise<void> {
    return this.runner.stopAndDrain();
  }
}
