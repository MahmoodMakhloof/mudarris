import { Inject, Injectable, Logger, type OnApplicationBootstrap, type OnApplicationShutdown, type OnModuleDestroy } from '@nestjs/common';
import { CLOCK, type Clock } from '../common/clock';
import { IntervalRunner } from '../common/interval-runner';
import { ENV, type Env } from '../config/env.module';
import { InvoiceJob } from './invoice-job';

/** First run after boot (or after one interval, if shorter). */
const BOOT_DELAY_MS = 30_000;
/** Long enough for the rest of a pasted list to arrive, short enough for the teacher to find the month's accounts there. */
const SOON_MS = 2_000;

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
  private readonly enabled: boolean;
  private readonly waiting = new Map<string, NodeJS.Timeout>();
  private readonly running = new Set<Promise<void>>();

  constructor(
    @Inject(ENV) env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    private readonly job: InvoiceJob,
  ) {
    this.enabled = env.INVOICE_JOB_ENABLED;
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

  /**
   * Students were added, moved or priced: their invoices of the month do not wait for the next hour, or a teacher's first look at his
   * accounts would find that nobody owes him anything. The wait starts at the first call, so a long list is one run or a few; the run
   * takes the tenant's lock, so it sees whatever was being written when it started.
   */
  soon(tenantId: string): void {
    if (!this.enabled || this.runner.stopping || this.waiting.has(tenantId)) return;
    const timer = setTimeout(() => {
      this.waiting.delete(tenantId);
      const run = this.job
        .runFor(tenantId, new Date(this.clock()))
        .then(
          () => undefined,
          (err: Error) => this.logger.error(`invoices of tenant ${tenantId} failed, left to the hourly run: ${err.message}`, err.stack),
        )
        .finally(() => this.running.delete(run));
      this.running.add(run);
    }, SOON_MS).unref();
    this.waiting.set(tenantId, timer);
  }

  private async runOnce(): Promise<void> {
    const r = await this.job.runOnce(new Date(this.clock()));
    if (r.created > 0 || r.failed.length > 0) {
      this.logger.log(`invoice job: ${r.tenants} tenants, ${r.created} invoices created, ${r.failed.length} failed`);
    }
  }

  /** Runs before any OnApplicationShutdown hook (the DB pool closes there): stop and drain. */
  onModuleDestroy(): Promise<void> {
    return this.stop();
  }

  onApplicationShutdown(): Promise<void> {
    return this.stop();
  }

  private async stop(): Promise<void> {
    const drained = this.runner.stopAndDrain();
    for (const timer of this.waiting.values()) clearTimeout(timer);
    this.waiting.clear();
    await Promise.all([drained, ...this.running]);
  }
}
