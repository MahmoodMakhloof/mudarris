import { Inject, Injectable, Logger, type OnApplicationBootstrap, type OnApplicationShutdown, type OnModuleDestroy } from '@nestjs/common';
import { CLOCK, type Clock } from '../common/clock';
import { IntervalRunner } from '../common/interval-runner';
import { ENV, type Env } from '../config/env.module';
import { InvoiceJob } from './invoice-job';

/** First run after boot (or after one interval, if shorter). */
const BOOT_DELAY_MS = 30_000;

/**
 * Runs the monthly invoice job in-process when INVOICE_JOB_ENABLED: once shortly after boot,
 * then every INVOICE_JOB_INTERVAL_MS (see IntervalRunner: no overlap, unref'd timers, drained on
 * shutdown before the database pool closes). Several API processes may run it at once: that is
 * safe by construction (tenant seq lock + ON CONFLICT DO NOTHING), only wasted work.
 */
@Injectable()
export class InvoiceScheduler implements OnApplicationBootstrap, OnModuleDestroy, OnApplicationShutdown {
  private readonly logger = new Logger(InvoiceScheduler.name);
  private readonly runner: IntervalRunner;

  constructor(
    @Inject(ENV) env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    private readonly job: InvoiceJob,
  ) {
    this.runner = new IntervalRunner({
      name: 'invoice job',
      enabled: env.INVOICE_JOB_ENABLED,
      intervalMs: env.INVOICE_JOB_INTERVAL_MS,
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
    if (r.created > 0 || r.failed.length > 0) {
      this.logger.log(`invoice job: ${r.tenants} tenants, ${r.created} invoices created, ${r.failed.length} failed`);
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
