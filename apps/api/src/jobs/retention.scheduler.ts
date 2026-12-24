import { Inject, Injectable, Logger, type OnApplicationBootstrap, type OnApplicationShutdown, type OnModuleDestroy } from '@nestjs/common';
import { CLOCK, type Clock } from '../common/clock';
import { IntervalRunner } from '../common/interval-runner';
import { ENV, type Env } from '../config/env.module';
import { ErasedFilesJob } from '../privacy/erased-files.job';
import { RetentionJob } from './retention.job';

/** First run 10 minutes after boot (or after one interval, if shorter). */
const BOOT_DELAY_MS = 600_000;

/** Runs the retention job in-process when RETENTION_JOB_ENABLED, every RETENTION_JOB_INTERVAL_MS (see IntervalRunner). */
@Injectable()
export class RetentionScheduler implements OnApplicationBootstrap, OnModuleDestroy, OnApplicationShutdown {
  private readonly logger = new Logger(RetentionScheduler.name);
  private readonly runner: IntervalRunner;

  constructor(
    @Inject(ENV) env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    private readonly job: RetentionJob,
    private readonly erased: ErasedFilesJob,
  ) {
    this.runner = new IntervalRunner({
      name: 'retention job',
      enabled: env.RETENTION_JOB_ENABLED,
      intervalMs: env.RETENTION_JOB_INTERVAL_MS,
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
    if (r.syncCommands + r.notifications + r.resetTokens > 0) {
      this.logger.log(`retention: ${r.syncCommands} sync commands, ${r.notifications} notifications, ${r.resetTokens} reset tokens pruned`);
    }
    const e = await this.erased.runOnce(new Date(this.clock()));
    if (e.erasures > 0) this.logger.log(`erased: ${e.files} files of ${e.erasures} erasures`);
  }

  /** Runs before any OnApplicationShutdown hook (the DB pool closes there): stop and drain. */
  async onModuleDestroy(): Promise<void> {
    await this.runner.stopAndDrain();
  }

  onApplicationShutdown(): Promise<void> {
    return this.runner.stopAndDrain();
  }
}
