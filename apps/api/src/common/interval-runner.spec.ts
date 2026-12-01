import type { Logger } from '@nestjs/common';
import { IntervalRunner } from './interval-runner';

const logger = { log: jest.fn(), error: jest.fn(), warn: jest.fn() } as unknown as Logger;
const mk = (run: () => Promise<void>, o: Partial<{ enabled: boolean; intervalMs: number; bootDelayMs: number }> = {}) =>
  new IntervalRunner({ name: 't', enabled: true, intervalMs: 1000, bootDelayMs: 300, run, logger, ...o });

describe('IntervalRunner', () => {
  beforeEach(() => jest.useFakeTimers());
  afterEach(() => jest.useRealTimers());

  it('first run at bootDelayMs, then every interval', async () => {
    const run = jest.fn().mockResolvedValue(undefined);
    const r = mk(run);
    r.start();
    await jest.advanceTimersByTimeAsync(299);
    expect(run).toHaveBeenCalledTimes(0);
    await jest.advanceTimersByTimeAsync(1);
    expect(run).toHaveBeenCalledTimes(1);
    await jest.advanceTimersByTimeAsync(1000);
    expect(run).toHaveBeenCalledTimes(2);
    await r.stopAndDrain();
  });

  it('uses min(bootDelayMs, intervalMs) for the first run', async () => {
    const run = jest.fn().mockResolvedValue(undefined);
    const r = mk(run, { intervalMs: 100, bootDelayMs: 5000 });
    r.start();
    await jest.advanceTimersByTimeAsync(99);
    expect(run).not.toHaveBeenCalled();
    await jest.advanceTimersByTimeAsync(1);
    expect(run).toHaveBeenCalled();
    await r.stopAndDrain();
  });

  it('never overlaps a run that takes 3 intervals', async () => {
    let active = 0;
    let max = 0;
    const run = jest.fn(async () => {
      active++;
      max = Math.max(max, active);
      await new Promise((res) => setTimeout(res, 3000));
      active--;
    });
    const r = mk(run);
    r.start();
    await jest.advanceTimersByTimeAsync(8000);
    expect(max).toBe(1);
    expect(run.mock.calls.length).toBeGreaterThanOrEqual(2);
    const drained = r.stopAndDrain();
    await jest.advanceTimersByTimeAsync(3000);
    await drained;
    expect(active).toBe(0);
  });

  it('stopAndDrain awaits the in-flight run and nothing starts afterwards', async () => {
    let finished = false;
    const run = jest.fn(async () => {
      await new Promise((res) => setTimeout(res, 2000));
      finished = true;
    });
    const r = mk(run);
    r.start();
    await jest.advanceTimersByTimeAsync(300);
    expect(run).toHaveBeenCalledTimes(1);
    const drained = r.stopAndDrain();
    await jest.advanceTimersByTimeAsync(2000);
    await drained;
    expect(finished).toBe(true);
    await jest.advanceTimersByTimeAsync(10_000);
    expect(run).toHaveBeenCalledTimes(1);
  });

  it('enabled:false never runs', async () => {
    const run = jest.fn().mockResolvedValue(undefined);
    const r = mk(run, { enabled: false });
    r.start();
    await jest.advanceTimersByTimeAsync(10_000);
    expect(run).not.toHaveBeenCalled();
    await r.stopAndDrain();
  });

  it('logs a failing run and keeps ticking', async () => {
    const run = jest.fn().mockRejectedValue(new Error('boom'));
    const r = mk(run);
    r.start();
    await jest.advanceTimersByTimeAsync(1300);
    expect(run).toHaveBeenCalledTimes(2);
    expect(logger.error).toHaveBeenCalled();
    await r.stopAndDrain();
  });
});
