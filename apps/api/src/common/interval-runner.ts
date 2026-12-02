import type { Logger } from '@nestjs/common';

export interface IntervalRunnerOptions {
  name: string;
  enabled: boolean;
  intervalMs: number;
  bootDelayMs: number;
  /** `signal` aborts when stopAndDrain() starts: a looping run should end after its current step. */
  run: (signal: AbortSignal) => Promise<void>;
  logger: Logger;
}

/**
 * setTimeout(min(bootDelayMs, intervalMs)) + setInterval, both unref'd. A tick that finds the
 * previous run still going is skipped (the in-flight promise is the `running` flag), so one
 * process never overlaps itself. A failing run is logged and never stops the timers.
 * stopAndDrain() stops the timers, aborts `signal` (so a looping run stops after its current step)
 * and awaits the in-flight run (call it from OnModuleDestroy,
 * before the database pool closes). Safe to call more than once.
 */
export class IntervalRunner {
  private bootTimer: NodeJS.Timeout | undefined;
  private intervalTimer: NodeJS.Timeout | undefined;
  private inFlight: Promise<void> | undefined;
  private stopped = false;
  private readonly abort = new AbortController();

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
      await this.opts.run(this.abort.signal);
    } catch (err) {
      this.opts.logger.error(`${this.opts.name} run failed: ${(err as Error).message}`, (err as Error).stack);
    }
  }

  /** True once stopAndDrain() has started. */
  get stopping(): boolean {
    return this.stopped;
  }

  async stopAndDrain(): Promise<void> {
    this.stopped = true;
    this.abort.abort();
    clearTimeout(this.bootTimer);
    clearInterval(this.intervalTimer);
    await this.inFlight;
  }
}
