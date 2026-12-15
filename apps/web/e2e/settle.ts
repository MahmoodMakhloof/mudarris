import type { Page, Request } from '@playwright/test';

// Like waitForLoadState('networkidle') with an explicit quiet window: every request counts, router prefetches
// included (every route the Header and Footer link to exists, so a pending prefetch is now a real failure).
export async function settle(page: Page, quietMs = 500, timeoutMs = 15_000): Promise<void> {
  const inflight = new Set<Request>();
  const add = (r: Request) => {
    inflight.add(r);
  };
  const done = (r: Request) => inflight.delete(r);
  page.on('request', add);
  page.on('requestfinished', done);
  page.on('requestfailed', done);
  try {
    await page.waitForLoadState('load');
    const deadline = Date.now() + timeoutMs;
    let quietSince = Date.now();
    while (Date.now() < deadline) {
      if (inflight.size > 0) quietSince = Date.now();
      else if (Date.now() - quietSince >= quietMs) return;
      await page.waitForTimeout(50);
    }
    throw new Error(`settle: still in flight after ${timeoutMs} ms: ${[...inflight].map((r) => r.url()).join(', ')}`);
  } finally {
    page.off('request', add);
    page.off('requestfinished', done);
    page.off('requestfailed', done);
  }
}
