import { Inject, Injectable, Optional } from '@nestjs/common';
import { SUBSCRIPTION_SERVICE_NOW } from '../billing/billing.tokens';
import { cairoDay } from '../billing/subscription-machine';
import { mrrPiasters } from '../billing/mrr';
import { ADMIN_READ_REPO, type AdminReadRepo } from './admin.read';

export { mrrPiasters };

export interface MrrEvent { mrrBefore: bigint; mrrAfter: bigint }

/**
 * MRR movement from subscription events that changed a tenant's MRR (each carries mrrBefore/mrrAfter, written by
 * SubscriptionService). new = 0 -> >0, churned = >0 -> 0, expansion = both >0 and up; a downgrade (both >0 and
 * down) counts as churned (contraction). net = new + expansion - churned. MRR is active-only, so a past_due
 * tenant that later pays shows as churned then new.
 */
export function mrrMovements(events: readonly MrrEvent[]): { newMrr: bigint; churnedMrr: bigint; expansion: bigint; net: bigint } {
  let newMrr = 0n;
  let churnedMrr = 0n;
  let expansion = 0n;
  for (const e of events) {
    if (e.mrrBefore === e.mrrAfter) continue;
    if (e.mrrBefore === 0n) newMrr += e.mrrAfter;
    else if (e.mrrAfter === 0n) churnedMrr += e.mrrBefore;
    else if (e.mrrAfter > e.mrrBefore) expansion += e.mrrAfter - e.mrrBefore;
    else churnedMrr += e.mrrBefore - e.mrrAfter;
  }
  return { newMrr, churnedMrr, expansion, net: newMrr + expansion - churnedMrr };
}

export const FUNNEL_MILESTONES = ['group_created', 'students_added', 'attendance_taken', 'invoices_issued', 'family_code_shared', 'family_code_redeemed'] as const;

export interface FunnelRow { tenantId: string; createdAt: Date; milestones: readonly string[]; firstPaidAt: Date | null }

/** Monday (Cairo calendar) of the week containing the instant, as YYYY-MM-DD. */
export function cohortWeek(d: Date): string {
  const day = cairoDay(d);
  const t = Date.UTC(+day.slice(0, 4), +day.slice(5, 7) - 1, +day.slice(8, 10));
  const dow = new Date(t).getUTCDay(); // 0 = Sunday
  return new Date(t - ((dow + 6) % 7) * 86_400_000).toISOString().slice(0, 10);
}

/**
 * Sign-ups, then each onboarding milestone (tenants that reached it), then trial-to-paid (tenants with a
 * successful payment) overall and by sign-up cohort week.
 */
export function funnel(rows: readonly FunnelRow[]) {
  const milestones = FUNNEL_MILESTONES.map((key) => ({ key, count: rows.filter((r) => r.milestones.includes(key)).length }));
  const weeks = new Map<string, { signups: number; paid: number }>();
  for (const r of rows) {
    const w = cohortWeek(r.createdAt);
    const c = weeks.get(w) ?? { signups: 0, paid: 0 };
    c.signups++;
    if (r.firstPaidAt) c.paid++;
    weeks.set(w, c);
  }
  const paid = rows.filter((r) => r.firstPaidAt).length;
  return {
    signups: rows.length,
    milestones,
    paid,
    trialToPaidRate: rows.length ? Math.round((paid / rows.length) * 1000) / 1000 : 0,
    cohorts: [...weeks].sort((a, b) => a[0].localeCompare(b[0])).map(([weekStart, c]) => ({ weekStart, signups: c.signups, paid: c.paid, rate: c.signups ? Math.round((c.paid / c.signups) * 1000) / 1000 : 0 })),
  };
}

const DAY = 86_400_000;

@Injectable()
export class AdminMetricsService {
  constructor(@Inject(ADMIN_READ_REPO) private readonly repo: AdminReadRepo, @Optional() @Inject(SUBSCRIPTION_SERVICE_NOW) private readonly now: () => Date = () => new Date()) {}

  /** Money is piasters as strings (bigint-safe JSON) plus EGP strings. */
  async mrr(q: { from?: Date; to?: Date }) {
    const to = q.to ?? this.now();
    const from = q.from ?? new Date(to.getTime() - 30 * DAY);
    const [subs, events] = await Promise.all([this.repo.mrrSubscriptions(), this.repo.mrrEvents(from, to)]);
    const current = mrrPiasters(subs);
    const m = mrrMovements(events);
    return {
      from: from.toISOString(),
      to: to.toISOString(),
      mrrPiasters: current.toString(),
      activeSubscriptions: subs.filter((s) => s.status === 'active').length,
      newMrr: m.newMrr.toString(),
      churnedMrr: m.churnedMrr.toString(),
      expansion: m.expansion.toString(),
      net: m.net.toString(),
    };
  }

  async funnel(q: { from?: Date; to?: Date }) {
    const to = q.to ?? this.now();
    const from = q.from ?? new Date(to.getTime() - 90 * DAY);
    return { from: from.toISOString(), to: to.toISOString(), ...funnel(await this.repo.funnelRows(from, to)) };
  }
}
