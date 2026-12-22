import { Inject, Injectable, Logger, type OnApplicationBootstrap, type OnApplicationShutdown, type OnModuleDestroy } from '@nestjs/common';
import { CLOCK, type Clock } from '../common/clock';
import { IntervalRunner } from '../common/interval-runner';
import { ENV, type Env } from '../config/env.module';
import { BillingJob } from './billing.job';
import { LifecycleJob } from './lifecycle.job';

/** First run 2 minutes after boot (or after one interval, if shorter). */
const BOOT_DELAY_MS = 120_000;

/**
 * Runs the billing job in-process when BILLING_JOBS_ENABLED, every BILLING_JOB_INTERVAL_MS (hourly).
 * The job gates daily actions on the Cairo day and billing_events dedupe, so a tick never double-acts.
 *
 * With BILLING_GATEWAY=off it never runs: a trial that expired would have no way to pay, so while payments
 * are closed nothing expires, nobody is reminded and nobody is suspended.
 */
@Injectable()
export class BillingScheduler implements OnApplicationBootstrap, OnModuleDestroy, OnApplicationShutdown {
  private readonly logger = new Logger(BillingScheduler.name);
  private readonly runner: IntervalRunner;
  private readonly paymentsClosed: boolean;

  constructor(
    @Inject(ENV) env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    private readonly job: BillingJob,
    private readonly lifecycle: LifecycleJob,
  ) {
    this.paymentsClosed = env.BILLING_GATEWAY === 'off';
    this.runner = new IntervalRunner({
      name: 'billing job',
      enabled: env.BILLING_JOBS_ENABLED && env.BILLING_GATEWAY !== 'off',
      intervalMs: env.BILLING_JOB_INTERVAL_MS,
      bootDelayMs: BOOT_DELAY_MS,
      run: () => this.runOnce(),
      logger: this.logger,
    });
  }

  onApplicationBootstrap(): void {
    if (this.paymentsClosed) {
      this.logger.warn('billing: payments are closed (BILLING_GATEWAY=off): the billing job does not run and no trial expires');
    }
    this.runner.start();
  }

  private async runOnce(): Promise<void> {
    const now = new Date(this.clock());
    const r = await this.job.runOnce(now);
    const acted = r.trialsExpired + r.charged + r.reminded + r.retried + r.suspended + r.reconciled + r.referralsRetried;
    if (acted > 0 || r.failed.length > 0) {
      this.logger.log(
        `billing: ${r.trialsExpired} trials expired, ${r.charged} charged, ${r.reminded} reminded, ${r.retried} retried, ${r.suspended} suspended, ${r.reconciled} reconciled, ${r.referralsRetried} referral rewards retried, ${r.failed.length} failed`,
      );
    }
    // Nudge pass after the billing pass; an error here never hides the billing result above.
    try {
      const l = await this.lifecycle.runOnce(now);
      if (l.sent > 0 || l.failed.length > 0) this.logger.log(`lifecycle: ${l.sent} sent, ${l.skipped} skipped, ${l.failed.length} failed`);
    } catch (e) {
      this.logger.error(`lifecycle pass failed: ${e instanceof Error ? e.message : 'error'}`);
    }
  }

  async onModuleDestroy(): Promise<void> {
    await this.runner.stopAndDrain();
  }

  onApplicationShutdown(): Promise<void> {
    return this.runner.stopAndDrain();
  }
}
