import { Inject, Injectable, Logger, type OnApplicationBootstrap, type OnApplicationShutdown, type OnModuleDestroy } from '@nestjs/common';
import { CLOCK, type Clock } from '../common/clock';
import { IntervalRunner } from '../common/interval-runner';
import { ENV, type Env } from '../config/env.module';
import { DailySummaryJob } from './daily-summary.job';
import { FeeReminderJob } from './fee-reminder.job';

/** First run after boot (or after one interval, if shorter). */
const BOOT_DELAY_MS = 60_000;

/**
 * Runs what families are told at the end of a day, the summary and the fee reminders, in-process when SUMMARY_JOB_ENABLED: once
 * shortly after boot, then every SUMMARY_JOB_INTERVAL_MS (see IntervalRunner: no overlap within a process, unref'd timers,
 * drained on shutdown before the database pool closes). Several API processes may run it at once: the per-tenant unique dedupe
 * keys make that safe, only wasted work.
 */
@Injectable()
export class FamilyEveningScheduler implements OnApplicationBootstrap, OnModuleDestroy, OnApplicationShutdown {
  private readonly logger = new Logger(FamilyEveningScheduler.name);
  private readonly runner: IntervalRunner;

  constructor(
    @Inject(ENV) env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    private readonly summary: DailySummaryJob,
    private readonly fees: FeeReminderJob,
  ) {
    this.runner = new IntervalRunner({
      name: 'family evening jobs',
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
    const now = new Date(this.clock());
    for (const [name, r] of [
      ['daily summary', await this.summary.runOnce(now)],
      ['fee reminders', await this.fees.runOnce(now)],
    ] as const) {
      if (r.sent > 0 || r.failed.length > 0) this.logger.log(`${name}: ${r.tenants} tenants, ${r.sent} notifications, ${r.failed.length} failed`);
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
