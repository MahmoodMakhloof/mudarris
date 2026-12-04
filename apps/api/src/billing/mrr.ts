import type { BillingInterval } from './plans';
import { toPiasters } from './piasters';

export interface MrrSub { status: string; interval: BillingInterval; priceEgp: string }

/** One subscription's monthly recurring revenue in piasters: annual price / 12 rounded half-up. */
export function monthlyPiasters(priceEgp: string, interval: BillingInterval): bigint {
  const p = toPiasters(priceEgp);
  return interval === 'year' ? (p + 6n) / 12n : p;
}

/** MRR in piasters: active subscriptions only (trial, past_due, suspended and cancelled contribute 0). */
export function mrrPiasters(subs: readonly MrrSub[]): bigint {
  let total = 0n;
  for (const s of subs) if (s.status === 'active') total += monthlyPiasters(s.priceEgp, s.interval);
  return total;
}
