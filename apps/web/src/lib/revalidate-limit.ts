// In-memory token buckets for /web-api/revalidate: a coarse per-client-IP bucket (30 per minute) checked before any
// upstream call, and a per-verified-teacher bucket (10 per minute) checked after the API has authenticated the token.
// One web process; a restart resets it, which is fine for a cache-bust.

const WINDOW_MS = 60_000;
const MAX_KEYS = 5000;

function limiter(limit: number) {
  const buckets = new Map<string, { tokens: number; at: number }>();
  return {
    clear: () => buckets.clear(),
    allow(key: string, now = Date.now()): boolean {
      if (buckets.size > MAX_KEYS) {
        for (const [k, b] of buckets) if (now - b.at > WINDOW_MS) buckets.delete(k);
        if (buckets.size > MAX_KEYS) buckets.clear();
      }
      const b = buckets.get(key) ?? { tokens: limit, at: now };
      b.tokens = Math.min(limit, b.tokens + ((now - b.at) / WINDOW_MS) * limit);
      b.at = now;
      if (b.tokens < 1) {
        buckets.set(key, b);
        return false;
      }
      b.tokens -= 1;
      buckets.set(key, b);
      return true;
    },
  };
}

const perUser = limiter(10);
const perIp = limiter(30);

/** For tests. */
export function resetBuckets(): void {
  perUser.clear();
  perIp.clear();
}

/** Per verified teacher, 10 per minute. */
export const allow = (key: string, now?: number): boolean => perUser.allow(key, now);

/** Per client IP, 30 per minute. */
export const allowIp = (ip: string, now?: number): boolean => perIp.allow(ip, now);
