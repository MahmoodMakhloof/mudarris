import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { SubStatus } from '../subscription-machine';
import type { Trx } from '../subscription.service';

export interface LifecycleCandidate {
  tenantId: string;
  status: SubStatus;
  /** The subscription id: the "trial id" period key. */
  subscriptionId: string;
  /** When the subscription (so the trial) began. */
  startedAt: Date;
  planName: string;
  trialEndsAt: Date | null;
  currentPeriodEnd: Date | null;
  /** When the subscription was last suspended (billing_events), or null. */
  suspendedAt: Date | null;
  hasPaid: boolean;
}

/** Persistence port for LifecycleJob (platform transactions). The Kysely implementation is below; tests use an in-memory one. */
export interface LifecycleStore {
  /** Subscriptions that can still receive a nudge: trial and suspended. */
  listCandidates(trx: Trx): Promise<LifecycleCandidate[]>;
  wasSent(trx: Trx, tenantId: string, kind: string, periodKey: string): Promise<boolean>;
  /** Atomic dedupe gate on UNIQUE (tenant_id, kind, period_key): true only for the caller that inserted the row. */
  claim(trx: Trx, tenantId: string, kind: string, periodKey: string, at: Date): Promise<boolean>;
}
export const LIFECYCLE_STORE = Symbol('LIFECYCLE_STORE');

@Injectable()
export class KyselyLifecycleStore implements LifecycleStore {
  async listCandidates(trx: Trx): Promise<LifecycleCandidate[]> {
    const rows = await trx
      .selectFrom('subscriptions as s')
      .innerJoin('plans as p', 'p.code', 's.plan_code')
      .select([
        's.tenant_id', 's.status', 's.id', 's.created_at', 'p.name_ar', 's.trial_ends_at', 's.current_period_end', 's.updated_at',
        sql<Date | null>`(select max(e.created_at) from billing_events e where e.tenant_id = s.tenant_id and e.type = 'suspended')`.as('suspended_at'),
        sql<boolean>`exists (select 1 from billing_payments p where p.tenant_id = s.tenant_id and p.status = 'success')`.as('has_paid'),
      ])
      .where('s.status', 'in', ['trial', 'suspended'])
      .execute();
    return rows.map((r) => ({
      tenantId: r.tenant_id,
      status: r.status,
      subscriptionId: r.id,
      startedAt: r.created_at,
      planName: r.name_ar,
      trialEndsAt: r.trial_ends_at,
      currentPeriodEnd: r.current_period_end,
      suspendedAt: r.status === 'suspended' ? (r.suspended_at ?? r.updated_at) : null,
      hasPaid: r.has_paid,
    }));
  }

  async wasSent(trx: Trx, tenantId: string, kind: string, periodKey: string): Promise<boolean> {
    const r = await trx.selectFrom('lifecycle_events').select('kind').where('tenant_id', '=', tenantId).where('kind', '=', kind).where('period_key', '=', periodKey).executeTakeFirst();
    return !!r;
  }

  async claim(trx: Trx, tenantId: string, kind: string, periodKey: string, at: Date): Promise<boolean> {
    const r = await trx
      .insertInto('lifecycle_events')
      .values({ tenant_id: tenantId, kind, period_key: periodKey, sent_at: at })
      .onConflict((oc) => oc.columns(['tenant_id', 'kind', 'period_key']).doNothing())
      .returning('kind')
      .executeTakeFirst();
    return !!r;
  }
}
