import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import { newId } from '../common/ids';
import { lockTenantSeq } from '../sync/sync-writer';
import type { SubState } from './subscription-machine';
import type { PlanChange, SaveOpts, SubRecord, SubscriptionRepo, SummaryRow, Trx, UsageCounter } from './subscription.service';

/**
 * LOCK ORDER (deadlock rule, see sync-writer.ts): every transaction that writes tenant_billing_summary takes
 * the tenant seq lock (lockTenantSeq, tenant_sync_state) FIRST and the subscriptions row lock (FOR UPDATE) SECOND.
 * Sync commands already hold the seq lock when they run a plan-limit check, so limit checks and GET reads use the
 * non-locking load (lock=false); only SubscriptionService writers lock the row, and they call lockSeq before it.
 */
const SCHEDULE_TYPES = ['plan_change_scheduled', 'plan_change_cleared'];

@Injectable()
export class KyselySubscriptionRepo implements SubscriptionRepo {
  async lockSeq(trx: Trx, tenantId: string): Promise<void> {
    await lockTenantSeq(trx, tenantId);
  }

  async load(trx: Trx, tenantId: string, lock = true): Promise<SubRecord | null> {
    // One subscription row per tenant; writers lock it so concurrent webhook/job writers serialise.
    let q = trx.selectFrom('subscriptions').selectAll().where('tenant_id', '=', tenantId);
    if (lock) q = q.forUpdate();
    const r = await q.executeTakeFirst();
    if (!r) return null;
    return {
      id: r.id,
      priceEgp: r.price_egp,
      state: {
        status: r.status,
        planCode: r.plan_code,
        interval: r.interval,
        trialEndsAt: r.trial_ends_at,
        currentPeriodEnd: r.current_period_end,
        pastDueSince: r.past_due_since,
        autoRenew: r.auto_renew,
        cancelAtPeriodEnd: r.cancel_at_period_end,
        creditMonths: r.credit_months,
        paymentMethod: r.payment_method,
      },
    };
  }

  async save(trx: Trx, tenantId: string, s: SubState, opts: SaveOpts = {}): Promise<void> {
    await trx
      .updateTable('subscriptions')
      .set({
        status: s.status,
        plan_code: s.planCode,
        interval: s.interval,
        trial_ends_at: s.trialEndsAt,
        current_period_end: s.currentPeriodEnd,
        past_due_since: s.pastDueSince,
        auto_renew: s.autoRenew,
        cancel_at_period_end: s.cancelAtPeriodEnd,
        credit_months: s.creditMonths,
        payment_method: s.paymentMethod,
        cancelled_at: s.status === 'cancelled' ? sql<Date>`coalesce(cancelled_at, now())` : null,
        // Only a payment starts a new period; other changes keep the start.
        ...(opts.periodStart ? { current_period_start: opts.periodStart } : {}),
        // price_egp is a snapshot written only when a payment is applied.
        ...(opts.priceEgp !== undefined ? { price_egp: opts.priceEgp } : {}),
      })
      .where('tenant_id', '=', tenantId)
      .execute();
  }

  async setTenantStatus(trx: Trx, tenantId: string, status: SubState['status']): Promise<void> {
    await trx.updateTable('tenants').set({ status }).where('id', '=', tenantId).execute();
  }

  async writeSummary(trx: Trx, tenantId: string, r: SummaryRow): Promise<void> {
    // The summary is a synced table: the change-feed trigger needs the tenant seq lock first.
    await lockTenantSeq(trx, tenantId);
    const v = {
      plan_code: r.planCode,
      plan_name: r.planName,
      status: r.status,
      trial_ends_at: r.trialEndsAt,
      current_period_end: r.currentPeriodEnd,
      active_students: r.activeStudents,
      active_assistants: r.activeAssistants,
      max_students: r.maxStudents,
      max_assistants: r.maxAssistants,
    };
    await trx
      .insertInto('tenant_billing_summary')
      .values({ tenant_id: tenantId, ...v })
      .onConflict((oc) => oc.column('tenant_id').doUpdateSet({ ...v, updated_at: sql<Date>`now()` }))
      .execute();
  }

  async addEvent(trx: Trx, tenantId: string, type: string, payload: Record<string, unknown>): Promise<void> {
    await trx.insertInto('billing_events').values({ id: newId(), tenant_id: tenantId, type, provider_event_id: null, payload: JSON.stringify(payload) }).execute();
  }

  async scheduledChange(trx: Trx, tenantId: string): Promise<PlanChange | null> {
    const row = await trx
      .selectFrom('billing_events')
      .select(['type', 'payload'])
      .where('tenant_id', '=', tenantId)
      .where('type', 'in', SCHEDULE_TYPES)
      .orderBy('created_at', 'desc')
      .orderBy('id', 'desc')
      .limit(1)
      .executeTakeFirst();
    if (!row || row.type !== 'plan_change_scheduled') return null;
    return row.payload as PlanChange;
  }
}

@Injectable()
export class KyselyUsageCounter implements UsageCounter {
  async count(trx: Trx, tenantId: string): Promise<{ students: number; assistants: number }> {
    const s = await trx
      .selectFrom('students')
      .select((eb) => eb.fn.countAll<string>().as('n'))
      .where('tenant_id', '=', tenantId)
      .where('status', '=', 'active')
      .where('deleted_at', 'is', null)
      .executeTakeFirstOrThrow();
    const a = await trx
      .selectFrom('memberships')
      .select((eb) => eb.fn.countAll<string>().as('n'))
      .where('tenant_id', '=', tenantId)
      .where('status', '=', 'active')
      .where('role', 'in', ['assistant', 'supervisor', 'cashier'])
      .executeTakeFirstOrThrow();
    return { students: Number(s.n), assistants: Number(a.n) };
  }
}
