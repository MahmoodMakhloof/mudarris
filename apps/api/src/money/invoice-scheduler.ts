import { Inject, Injectable, Logger, type OnApplicationBootstrap, type OnApplicationShutdown, type OnModuleDestroy } from '@nestjs/common';
import { CLOCK, type Clock } from '../common/clock';
import { ENV, type Env } from '../config/env.module';
import { InvoiceJob } from './invoice-job';

/** First run after boot (or after one interval, if shorter). */
const BOOT_DELAY_MS = 30_000;

/**
 * Runs the monthly invoice job in-process when INVOICE_JOB_ENABLED: once shortly after boot,
 * then every INVOICE_JOB_INTERVAL_MS. A tick that finds the previous run still going is
 * skipped (in-flight run promise acts as the `running` flag), so one process never overlaps itself. Several API processes may
 * run it at once: that is safe by construction (tenant seq lock + ON CONFLICT DO NOTHING),
 * only wasted work. Timers are unref'd and stopped on shutdown, and shutdown waits for an
 * in-flight run before the database pool closes.
 */
@Injectable()
export class InvoiceScheduler implements OnApplicationBootstrap, OnModuleDestroy, OnApplicationShutdown {
  private readonly logger = new Logger(InvoiceScheduler.name);
  private bootTimer: NodeJS.Timeout | undefined;
  private intervalTimer: NodeJS.Timeout | undefined;
  private inFlight: Promise<void> | undefined;
  private stopped = false;

  constructor(
    @Inject(ENV) private readonly env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    private readonly job: InvoiceJob,
  ) {}

  onApplicationBootstrap(): void {
    if (!this.env.INVOICE_JOB_ENABLED) return;
    const every = this.env.INVOICE_JOB_INTERVAL_MS;
    this.bootTimer = setTimeout(() => this.tick(), Math.min(BOOT_DELAY_MS, every)).unref();
    this.intervalTimer = setInterval(() => this.tick(), every).unref();
  }

  private tick(): void {
    if (this.stopped || this.inFlight) return;
    this.inFlight = this.runSafely().finally(() => {
      this.inFlight = undefined;
    });
  }

  private async runSafely(): Promise<void> {
    try {
      const r = await this.job.runOnce(new Date(this.clock()));
      if (r.created > 0 || r.failed.length > 0) {
        this.logger.log(`invoice job: ${r.tenants} tenants, ${r.created} invoices created, ${r.failed.length} failed`);
      }
    } catch (err) {
      this.logger.error(`invoice job run failed: ${(err as Error).message}`, (err as Error).stack);
    }
  }

  private stop(): void {
    this.stopped = true;
    clearTimeout(this.bootTimer);
    clearInterval(this.intervalTimer);
  }

  /** Runs before any OnApplicationShutdown hook (the DB pool closes there): stop and drain. */
  async onModuleDestroy(): Promise<void> {
    this.stop();
    await this.inFlight;
  }

  onApplicationShutdown(): void {
    this.stop();
  }
}
