import type { Page, Request } from '@playwright/test';

// Like waitForLoadState('networkidle'), but ignores speculative router prefetches (`Next-Router-Prefetch` / `_rsc`).
// Prefetches of routes that do not exist yet (/login, /signup until Tasks 11/13) stay pending forever in Chromium,
// so networkidle never fires on any page that renders the Header.
export async function settle(page: Page, quietMs = 500, timeoutMs = 15_000): Promise<void> {
  const inflight = new Set<Request>();
  const speculative = (r: Request) => r.headers()['next-router-prefetch'] !== undefined || new URL(r.url()).searchParams.has('_rsc');
  const add = (r: Request) => {
    if (!speculative(r)) inflight.add(r);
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
