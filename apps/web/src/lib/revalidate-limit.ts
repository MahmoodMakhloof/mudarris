// In-memory token bucket per access-token `sub` for /web-api/revalidate (10 per minute).
// One web process; a restart resets it, which is fine for a cache-bust.

const LIMIT = 10;
const WINDOW_MS = 60_000;
const MAX_KEYS = 5000;
const buckets = new Map<string, { tokens: number; at: number }>();

/** For tests. */
export function resetBuckets(): void {
  buckets.clear();
}

export function allow(key: string, now = Date.now()): boolean {
  if (buckets.size > MAX_KEYS) {
    for (const [k, b] of buckets) if (now - b.at > WINDOW_MS) buckets.delete(k);
    if (buckets.size > MAX_KEYS) buckets.clear();
  }
  const b = buckets.get(key) ?? { tokens: LIMIT, at: now };
  b.tokens = Math.min(LIMIT, b.tokens + ((now - b.at) / WINDOW_MS) * LIMIT);
  b.at = now;
  if (b.tokens < 1) {
    buckets.set(key, b);
    return false;
  }
  b.tokens -= 1;
  buckets.set(key, b);
  return true;
}

