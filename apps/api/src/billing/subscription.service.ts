import { Injectable } from '@nestjs/common';
import type { Transaction } from 'kysely';
import { apiError } from '../common/api-error';
import type { DB } from '../db/schema';
import type { PayMethod } from './payment-gateway';
import type { PlanCatalog } from './plan-catalog';
import { comparePlans, exceedsLimits, type BillingInterval, type PlanCode } from './plans';
import { monthlyPiasters } from './mrr';
import { addDaysCairo, addMonthsCairo, cairoDaysBetween, endOfCairoDayPlus, onPaymentSuccess, onRenewalFailure, type SubState } from './subscription-machine';

export type Trx = Transaction<DB>;

export interface SubRecord {
  id: string;
  state: SubState;
  /** What the current period was bought for (0.00 before the first payment). Plan prices change; this does not. */
  priceEgp: string;
}

export interface SaveOpts { periodStart?: Date; priceEgp?: string }

export interface PlanChange { planCode: PlanCode; interval: BillingInterval }

/** Row mirrored into tenant_billing_summary (the client-facing, synced billing state). */
export interface SummaryRow {
  planCode: PlanCode;
  planName: string;
  status: SubState['status'];
  trialEndsAt: Date | null;
  currentPeriodEnd: Date | null;
  activeStudents: number;
  activeAssistants: number;
  maxStudents: number | null;
  maxAssistants: number | null;
}

/** Active students (status 'active', not deleted) and assistants (active assistant|supervisor|cashier). */
export interface UsageCounter {
  count(trx: Trx, tenantId: string): Promise<{ students: number; assistants: number }>;
}

/** Persistence port. The Kysely implementation lives in subscription.repo.ts. */
export interface SubscriptionRepo {
  /** `lock` (default true) = SELECT ... FOR UPDATE; readers (limit checks, GET) pass false. */
  load(trx: Trx, tenantId: string, lock?: boolean): Promise<SubRecord | null>;
  /** Takes the tenant seq lock (tenant_sync_state); MUST precede the subscription row lock in any writing transaction. */
  lockSeq(trx: Trx, tenantId: string): Promise<void>;
  /** price_egp (snapshot) and current_period_start are written only when given (a payment); otherwise kept. */
  save(trx: Trx, tenantId: string, state: SubState, opts?: SaveOpts): Promise<void>;
  setTenantStatus(trx: Trx, tenantId: string, status: SubState['status']): Promise<void>;
  writeSummary(trx: Trx, tenantId: string, row: SummaryRow): Promise<void>;
  addEvent(trx: Trx, tenantId: string, type: string, payload: Record<string, unknown>): Promise<void>;
  /** The pending end-of-period plan change, or null. */
  scheduledChange(trx: Trx, tenantId: string): Promise<PlanChange | null>;
}

export const SUBSCRIPTION_REPO = Symbol('SUBSCRIPTION_REPO');
export const USAGE_COUNTER = Symbol('USAGE_COUNTER');

/** Renewal links are sent at most this many Cairo days before expiry; a payment further from the end covers an already-paid period. */
const DUPLICATE_PERIOD_DAYS = 4;

/**
 * The single writer of subscriptions, tenants.status, tenant_billing_summary and billing_events: every
 * method does all four in the caller's transaction. The caller must open it with
 * `withPlatform(db, fn, { tenantId })` (summary writes fire the change-feed trigger, so the repo takes
 * lockTenantSeq first).
 */
@Injectable()
export class SubscriptionService {
  constructor(
    private readonly repo: SubscriptionRepo,
    private readonly usage: UsageCounter,
    private readonly plans: PlanCatalog,
    private readonly now: () => Date = () => new Date(),
  ) {}

  /** Read-only: never locks (limit checks run inside sync commands that already hold the tenant seq lock). */
  async getForTenant(trx: Trx, tenantId: string): Promise<SubState> {
    return (await this.mustLoad(trx, tenantId, false)).state;
  }

  async applyPayment(
    trx: Trx,
    tenantId: string,
    /** `amountEgp` is what was paid: the payment's own amount, not today's list price. */
    p: { planCode: PlanCode; interval: BillingInterval; amountEgp: string; paidAt: Date; paymentMethod?: PayMethod | null; kind?: 'initial' | 'renewal' | 'upgrade' },
  ): Promise<SubState> {
    const rec = await this.mustLoadForWrite(trx, tenantId);
    const next = onPaymentSuccess(rec.state, p);
    // A payment landing while the current period still has more than the renewal-link horizon left covers a
    // period that is already paid (double-paid dunning link, early renewal): it still extends, and staff are alerted
    // so a refund can be handled manually.
    const covered = p.kind !== 'upgrade' && rec.state.status === 'active' && rec.state.currentPeriodEnd && cairoDaysBetween(p.paidAt, rec.state.currentPeriodEnd) > DUPLICATE_PERIOD_DAYS;
    if (covered) {
      await this.repo.addEvent(trx, tenantId, 'admin_alert', {
        reason: 'duplicate_period_payment', paidAt: p.paidAt.toISOString(), previousPeriodEnd: rec.state.currentPeriodEnd!.toISOString(),
        planCode: p.planCode, interval: p.interval,
      });
    }
    // A payment starts a fresh period; any stored downgrade is consumed by it.
    if (await this.repo.scheduledChange(trx, tenantId)) await this.repo.addEvent(trx, tenantId, 'plan_change_cleared', {});
    await this.commit(trx, tenantId, next, 'payment_applied', {
      planCode: p.planCode, interval: p.interval, paidAt: p.paidAt.toISOString(), from: rec.state.status,
    }, { periodStart: rec.state.status === 'active' && rec.state.currentPeriodEnd && rec.state.currentPeriodEnd > p.paidAt ? rec.state.currentPeriodEnd : p.paidAt, priceEgp: p.amountEgp });
    return next;
  }

  async markRenewalFailed(trx: Trx, tenantId: string, now: Date): Promise<SubState> {
    const rec = await this.mustLoadForWrite(trx, tenantId);
    // A late failure for an already-renewed period must not downgrade it.
    if (rec.state.currentPeriodEnd && rec.state.currentPeriodEnd.getTime() > now.getTime()) return rec.state;
    const next = onRenewalFailure(rec.state, now);
    if (next === rec.state || (next.status === rec.state.status && next.pastDueSince === rec.state.pastDueSince)) return rec.state;
    await this.commit(trx, tenantId, next, 'renewal_failed', { at: now.toISOString() });
    return next;
  }

  async suspend(trx: Trx, tenantId: string, reason: string): Promise<SubState> {
    const rec = await this.mustLoadForWrite(trx, tenantId);
    if (rec.state.status === 'cancelled' || rec.state.status === 'suspended') return rec.state;
    const next: SubState = { ...rec.state, status: 'suspended' };
    await this.commit(trx, tenantId, next, 'suspended', { reason });
    return next;
  }

  /** Period ended with cancelAtPeriodEnd set: the subscription becomes cancelled (tenants.status mirrors). */
  async cancel(trx: Trx, tenantId: string): Promise<SubState> {
    const rec = await this.mustLoadForWrite(trx, tenantId);
    if (rec.state.status !== 'active' || !rec.state.cancelAtPeriodEnd) return rec.state;
    const next: SubState = { ...rec.state, status: 'cancelled' };
    await this.commit(trx, tenantId, next, 'cancelled', {});
    return next;
  }

  /** Lifts a suspension: back to active/trial while paid time remains, otherwise a fresh past_due grace. */
  async restore(trx: Trx, tenantId: string): Promise<SubState> {
    const rec = await this.mustLoadForWrite(trx, tenantId);
    const s = rec.state;
    if (s.status !== 'suspended') return s;
    const now = this.now();
    let next: SubState;
    if (s.currentPeriodEnd && s.currentPeriodEnd > now) next = { ...s, status: 'active', pastDueSince: null };
    else if (!s.currentPeriodEnd && s.trialEndsAt && s.trialEndsAt > now) next = { ...s, status: 'trial' };
    else next = { ...s, status: 'past_due', pastDueSince: now };
    await this.commit(trx, tenantId, next, 'restored', { to: next.status });
    return next;
  }

  async setAutoRenew(trx: Trx, tenantId: string, autoRenew: boolean): Promise<SubState> {
    const rec = await this.mustLoadForWrite(trx, tenantId);
    const next = { ...rec.state, autoRenew };
    await this.commit(trx, tenantId, next, 'auto_renew_changed', { autoRenew });
    return next;
  }

  async cancelAtPeriodEnd(trx: Trx, tenantId: string): Promise<SubState> {
    const rec = await this.mustLoadForWrite(trx, tenantId);
    if (rec.state.status !== 'active') throw apiError(409, 'cancel_not_allowed');
    const next = { ...rec.state, cancelAtPeriodEnd: true };
    await this.commit(trx, tenantId, next, 'cancel_scheduled', {});
    return next;
  }

  async resume(trx: Trx, tenantId: string): Promise<SubState> {
    const rec = await this.mustLoadForWrite(trx, tenantId);
    if (!rec.state.cancelAtPeriodEnd) return rec.state;
    const next = { ...rec.state, cancelAtPeriodEnd: false };
    await this.commit(trx, tenantId, next, 'resumed', {});
    return next;
  }

  /**
   * Stores a downgrade (or interval change) to take effect when the current period ends; nothing
   * changes now. Refuses with `downgrade_over_limit` when current usage exceeds the target's limits.
   * An upgrade is immediate and needs a payment, so it is refused here.
   */
  async changePlanAtPeriodEnd(trx: Trx, tenantId: string, target: PlanChange): Promise<PlanChange> {
    const rec = await this.mustLoadForWrite(trx, tenantId);
    if (rec.state.status !== 'active') throw apiError(409, 'plan_change_not_allowed');
    const plan = await this.plans.get(trx, target.planCode);
    if (comparePlans(plan, await this.plans.get(trx, rec.state.planCode)) > 0) throw apiError(400, 'upgrade_requires_payment');
    if (exceedsLimits(plan, await this.usage.count(trx, tenantId))) throw apiError(409, 'downgrade_over_limit');
    await this.repo.addEvent(trx, tenantId, 'plan_change_scheduled', { ...target });
    return target;
  }

  /** Referral reward: extends an active period, otherwise banks months for the next activation. */
  async applyCredit(trx: Trx, tenantId: string, months: number): Promise<SubState> {
    if (!Number.isInteger(months) || months <= 0) throw new Error('credit months must be a positive integer');
    const rec = await this.mustLoadForWrite(trx, tenantId);
    const s = rec.state;
    if (s.status === 'cancelled') throw apiError(409, 'subscription_cancelled');
    const next: SubState =
      s.status === 'active' && s.currentPeriodEnd
        ? { ...s, currentPeriodEnd: addMonthsCairo(s.currentPeriodEnd, months) }
        : { ...s, creditMonths: s.creditMonths + months };
    await this.commit(trx, tenantId, next, 'credit_applied', { months });
    return next;
  }

  /**
   * Admin: more trial days. RULE: only a tenant in `trial` (end moves `days` Cairo days later; from now if the
   * stored end already passed but the job has not run) or one `suspended` that never paid (suspended after trial
   * expiry: back to `trial`, ending the end of the Cairo day `days` from today). Anything else: 409
   * `extend_trial_not_allowed` (a paid or cancelled subscription has no trial to extend).
   */
  async extendTrial(trx: Trx, tenantId: string, days: number): Promise<SubState> {
    if (!Number.isInteger(days) || days <= 0) throw new Error('trial days must be a positive integer');
    const rec = await this.mustLoadForWrite(trx, tenantId);
    const s = rec.state;
    const now = this.now();
    let next: SubState;
    if (s.status === 'trial') {
      const end = s.trialEndsAt && s.trialEndsAt > now ? addDaysCairo(s.trialEndsAt, days) : endOfCairoDayPlus(now, days);
      next = { ...s, trialEndsAt: end };
    } else if (s.status === 'suspended' && !s.currentPeriodEnd) {
      next = { ...s, status: 'trial', trialEndsAt: endOfCairoDayPlus(now, days) };
    } else {
      throw apiError(409, 'extend_trial_not_allowed');
    }
    await this.commit(trx, tenantId, next, 'trial_extended', { days, from: s.status, trialEndsAt: next.trialEndsAt!.toISOString() });
    return next;
  }

  /** Monthly revenue of a state in piasters (active only), at the price the tenant actually pays. */
  private mrrOf(s: SubState, priceEgp: string): bigint {
    return s.status === 'active' ? monthlyPiasters(priceEgp, s.interval) : 0n;
  }

  private async mustLoad(trx: Trx, tenantId: string, lock = true): Promise<SubRecord> {
    const rec = await this.repo.load(trx, tenantId, lock);
    if (!rec) throw apiError(404, 'subscription_not_found');
    return rec;
  }

  /** Lock order: tenant seq lock FIRST, then the subscription row (see subscription.repo.ts). */
  private async mustLoadForWrite(trx: Trx, tenantId: string): Promise<SubRecord> {
    await this.repo.lockSeq(trx, tenantId);
    return this.mustLoad(trx, tenantId, true);
  }

  private async commit(trx: Trx, tenantId: string, next: SubState, type: string, payload: Record<string, unknown>, opts?: SaveOpts): Promise<void> {
    // MRR movement for the admin metrics: recorded only when this change moves the tenant's MRR.
    const prev = await this.repo.load(trx, tenantId, false); // already locked by the writer
    if (prev) {
      const before = this.mrrOf(prev.state, prev.priceEgp);
      const after = this.mrrOf(next, opts?.priceEgp ?? prev.priceEgp);
      if (before !== after) payload = { ...payload, mrrBefore: before.toString(), mrrAfter: after.toString() };
    }
    await this.repo.save(trx, tenantId, next, opts);
    await this.repo.setTenantStatus(trx, tenantId, next.status);
    const u = await this.usage.count(trx, tenantId);
    const plan = await this.plans.get(trx, next.planCode);
    await this.repo.writeSummary(trx, tenantId, {
      planCode: next.planCode,
      planName: plan.nameAr,
      status: next.status,
      trialEndsAt: next.trialEndsAt,
      currentPeriodEnd: next.currentPeriodEnd,
      activeStudents: u.students,
      activeAssistants: u.assistants,
      maxStudents: plan.maxStudents,
      maxAssistants: plan.maxAssistants,
    });
    await this.repo.addEvent(trx, tenantId, type, payload);
  }
}
