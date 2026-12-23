import { Injectable, OnModuleInit } from '@nestjs/common';
import type { Transaction } from 'kysely';
import type { DB } from '../db/schema';
import { FeedRegistry } from '../sync/feed.registry';

const iso = (d: Date | null) => (d ? d.toISOString() : null);

/**
 * `tenant_billing_summary` in the change feed (id = tenantId). SubscriptionService is the only writer of the
 * summary row. No usage here: it would churn the feed (the app counts local students; assistants come from
 * GET /billing/subscription).
 */
@Injectable()
export class BillingSummaryFeed implements OnModuleInit {
  constructor(private readonly registry: FeedRegistry) {}

  onModuleInit(): void {
    this.registry.register({ entity: 'tenant_billing_summary', permission: null, load: (trx, ids) => loadBillingSummaries(trx, ids) });
  }
}

export async function loadBillingSummaries(trx: Transaction<DB>, ids: string[]): Promise<Map<string, object>> {
  if (ids.length === 0) return new Map();
  const rows = await trx
    .selectFrom('tenant_billing_summary as s')
    .leftJoin('subscriptions as u', 'u.tenant_id', 's.tenant_id')
    .select([
      's.tenant_id',
      's.plan_code',
      's.plan_name',
      's.status',
      's.trial_ends_at',
      's.current_period_end',
      's.max_students',
      's.max_assistants',
      'u.cancel_at_period_end',
      'u.past_due_since',
    ])
    .where('s.tenant_id', 'in', ids)
    .execute();
  return new Map(
    rows.map((r) => [
      r.tenant_id,
      {
        id: r.tenant_id,
        planCode: r.plan_code,
        planName: r.plan_name,
        status: r.status,
        trialEndsAt: iso(r.trial_ends_at),
        currentPeriodEnd: iso(r.current_period_end),
        cancelAtPeriodEnd: r.cancel_at_period_end ?? false,
        pastDueSince: iso(r.past_due_since),
        maxStudents: r.max_students,
        maxAssistants: r.max_assistants,
      },
    ]),
  );
}
