import type { Logger } from '@nestjs/common';

export interface IntervalRunnerOptions {
  name: string;
  enabled: boolean;
  intervalMs: number;
  bootDelayMs: number;
  run: () => Promise<void>;
  logger: Logger;
}

/**
 * setTimeout(min(bootDelayMs, intervalMs)) + setInterval, both unref'd. A tick that finds the
 * previous run still going is skipped (the in-flight promise is the `running` flag), so one
 * process never overlaps itself. A failing run is logged and never stops the timers.
 * stopAndDrain() stops the timers and awaits the in-flight run (call it from OnModuleDestroy,
 * before the database pool closes). Safe to call more than once.
 */
export class IntervalRunner {
  private bootTimer: NodeJS.Timeout | undefined;
  private intervalTimer: NodeJS.Timeout | undefined;
  private inFlight: Promise<void> | undefined;
  private stopped = false;

  constructor(private readonly opts: IntervalRunnerOptions) {}

  start(): void {
    if (!this.opts.enabled || this.stopped) return;
    const every = this.opts.intervalMs;
    this.bootTimer = setTimeout(() => this.tick(), Math.min(this.opts.bootDelayMs, every)).unref();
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
      await this.opts.run();
    } catch (err) {
      this.opts.logger.error(`${this.opts.name} run failed: ${(err as Error).message}`, (err as Error).stack);
    }
  }

  async stopAndDrain(): Promise<void> {
    this.stopped = true;
    clearTimeout(this.bootTimer);
    clearInterval(this.intervalTimer);
    await this.inFlight;
  }
}
