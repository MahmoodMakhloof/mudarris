import { Inject, Injectable, Logger, type OnApplicationBootstrap, type OnApplicationShutdown, type OnModuleDestroy } from '@nestjs/common';
import { CLOCK, type Clock } from '../common/clock';
import { IntervalRunner } from '../common/interval-runner';
import { ENV, type Env } from '../config/env.module';
import { BillingJob } from './billing.job';

/** First run 2 minutes after boot (or after one interval, if shorter). */
const BOOT_DELAY_MS = 120_000;

/**
 * Runs the billing job in-process when BILLING_JOBS_ENABLED, every BILLING_JOB_INTERVAL_MS (hourly).
 * The job gates daily actions on the Cairo day and billing_events dedupe, so a tick never double-acts.
 */
@Injectable()
export class BillingScheduler implements OnApplicationBootstrap, OnModuleDestroy, OnApplicationShutdown {
  private readonly logger = new Logger(BillingScheduler.name);
  private readonly runner: IntervalRunner;

  constructor(
    @Inject(ENV) env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    private readonly job: BillingJob,
  ) {
    this.runner = new IntervalRunner({
      name: 'billing job',
      enabled: env.BILLING_JOBS_ENABLED,
      intervalMs: env.BILLING_JOB_INTERVAL_MS,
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
    const acted = r.trialsExpired + r.charged + r.reminded + r.retried + r.suspended + r.reconciled + r.referralsRetried;
    if (acted > 0 || r.failed.length > 0) {
      this.logger.log(
        `billing: ${r.trialsExpired} trials expired, ${r.charged} charged, ${r.reminded} reminded, ${r.retried} retried, ${r.suspended} suspended, ${r.reconciled} reconciled, ${r.referralsRetried} referral rewards retried, ${r.failed.length} failed`,
      );
    }
  }

  async onModuleDestroy(): Promise<void> {
    await this.runner.stopAndDrain();
  }

  onApplicationShutdown(): Promise<void> {
    return this.runner.stopAndDrain();
  }
}
