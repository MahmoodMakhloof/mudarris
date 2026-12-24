import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql } from 'kysely';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { monthlyPiasters, type MrrSub } from '../billing/mrr';
import { exceedsLimits } from '../billing/plans';
import { withPlatform } from '../tenancy/with-platform';
import type { FunnelRow, MrrEvent } from './admin-metrics.service';

export const ADMIN_READ_REPO = Symbol('ADMIN_READ_REPO');

export interface TenantListQuery { plan?: string; state?: string; q?: string; limit: number; offset: number }

/**
 * Admin reads. Everything runs under withPlatform (server-side, behind AdminAnyGuard). Never selects card tokens,
 * fingerprints, payment `raw` or billing_events payloads (they can hold webhook bodies and encrypted tokens).
 */
export interface AdminReadRepo {
  listTenants(q: TenantListQuery): Promise<unknown[]>;
  tenantDetail(tenantId: string): Promise<unknown | null>;
  mrrSubscriptions(): Promise<MrrSub[]>;
  mrrEvents(from: Date, to: Date): Promise<MrrEvent[]>;
  funnelRows(from: Date, to: Date): Promise<FunnelRow[]>;
  listReferrals(q: { status?: string; limit: number }): Promise<unknown[]>;
  listPayments(q: { status?: string; tenantId?: string; limit: number }): Promise<unknown[]>;
  /** Trials and paid periods already over, or over within `days`, soonest first (at most 200). */
  listDue(days: number): Promise<unknown[]>;
}

export interface TenantListDbRow {
  id: string; slug: string | null; display_name: string; status: string; created_at: Date;
  plan_code: string | null; plan_name: string | null; plan_max_students: number | null; plan_max_assistants: number | null; interval: 'month' | 'year' | null; price_egp: string | null; sub_status: string | null;
  trial_ends_at: Date | null; current_period_end: Date | null; credit_months: number | null;
  active_students: string | number; assistants: string | number; flagged_students: string | number; last_activity_at: Date | null;
}

/**
 * List row mapping. mrrContributionPiasters: the subscription's price snapshot normalised exactly like mrrPiasters
 * (active only, annual / 12 half-up), as a string. overLimit: any active student flagged (`over_limit_at`) or usage
 * above the plan's limits (a plan without a student limit has none). lastActivityAt: latest `sync_commands.received_at` for
 * the tenant (every applied or rejected client command; sync_changes has no timestamp, and this is indexed by
 * (tenant_id, received_at)), null if the tenant never synced.
 */
export function mapTenantListRow(r: TenantListDbRow) {
  const students = Number(r.active_students);
  const assistants = Number(r.assistants);
  const overLimit = Number(r.flagged_students) > 0 || (r.plan_max_assistants !== null && exceedsLimits({ maxStudents: r.plan_max_students, maxAssistants: r.plan_max_assistants }, { students, assistants }));
  const mrr = r.plan_code && r.interval && r.price_egp && r.sub_status === 'active' ? monthlyPiasters(r.price_egp, r.interval) : 0n;
  return {
    id: r.id, slug: r.slug, name: r.display_name, status: r.status, createdAt: r.created_at.toISOString(),
    planCode: r.plan_code, planName: r.plan_name, interval: r.interval, priceEgp: r.price_egp, trialEndsAt: iso(r.trial_ends_at),
    currentPeriodEnd: iso(r.current_period_end), creditMonths: r.credit_months,
    activeStudents: students, assistants, mrrContributionPiasters: mrr.toString(), overLimit, lastActivityAt: iso(r.last_activity_at),
  };
}

const iso = (d: Date | null) => (d ? d.toISOString() : null);
const escapeLike = (s: string) => s.replace(/[\\%_]/g, (c) => `\\${c}`);

@Injectable()
export class KyselyAdminReadRepo implements AdminReadRepo {
  constructor(@Inject(KYSELY) private readonly db: Kysely<DB>) {}

  listTenants(q: TenantListQuery): Promise<unknown[]> {
    return withPlatform(this.db, async (trx) => {
      let query = trx
        .selectFrom('tenants as t')
        .leftJoin('subscriptions as s', 's.tenant_id', 't.id')
        .leftJoin('plans as pl', 'pl.code', 's.plan_code')
        .select((eb) => [
          't.id', 't.slug', 't.display_name', 't.status', 't.created_at', 's.plan_code', 'pl.name_ar as plan_name', 'pl.max_students as plan_max_students', 'pl.max_assistants as plan_max_assistants', 's.interval', 's.price_egp', 's.status as sub_status',
          's.trial_ends_at', 's.current_period_end', 's.credit_months',
          // One query: correlated subselects over the page's rows (indexed by tenant_id), no per-tenant round trips.
          eb.selectFrom('students as st').select(sql<string>`count(*)`.as('n')).whereRef('st.tenant_id', '=', 't.id').where('st.status', '=', 'active').where('st.deleted_at', 'is', null).as('active_students'),
          eb.selectFrom('students as st').select(sql<string>`count(*)`.as('n')).whereRef('st.tenant_id', '=', 't.id').where('st.status', '=', 'active').where('st.deleted_at', 'is', null).where('st.over_limit_at', 'is not', null).as('flagged_students'),
          eb.selectFrom('memberships as m').select(sql<string>`count(*)`.as('n')).whereRef('m.tenant_id', '=', 't.id').where('m.status', '=', 'active').where('m.role', 'in', ['assistant', 'supervisor', 'cashier']).as('assistants'),
          eb.selectFrom('sync_commands as c').select(sql<Date | null>`max(c.received_at)`.as('m')).whereRef('c.tenant_id', '=', 't.id').as('last_activity_at'),
        ])
        .orderBy('t.created_at', 'desc')
        .orderBy('t.id')
        .limit(q.limit)
        .offset(q.offset);
      if (q.plan) query = query.where('s.plan_code', '=', q.plan);
      if (q.state) query = query.where('t.status', '=', q.state as 'trial');
      if (q.q) {
        const like = `%${escapeLike(q.q)}%`;
        query = query.where((eb) => eb.or([eb('t.display_name', 'ilike', like), eb('t.slug', 'ilike', like), eb(sql<string>`t.id::text`, '=', q.q!.toLowerCase())]));
      }
      const rows = await query.execute();
      return rows.map((r) => mapTenantListRow(r as unknown as TenantListDbRow));
    });
  }

  async tenantDetail(tenantId: string): Promise<unknown | null> {
    // Tenant context is set (server-resolved id) so memberships/staff_users, which have no platform bypass, are readable.
    return withPlatform(
      this.db,
      async (trx) => {
        const t = await trx.selectFrom('tenants').selectAll().where('id', '=', tenantId).executeTakeFirst();
        if (!t) return null;
        const [sub, owner, payments, events, milestones, rewards, students, assistants] = await Promise.all([
          trx.selectFrom('subscriptions as s').innerJoin('plans as pl', 'pl.code', 's.plan_code').selectAll('s').select(['pl.name_ar', 'pl.max_students', 'pl.max_assistants']).where('s.tenant_id', '=', tenantId).executeTakeFirst(),
          trx.selectFrom('memberships as m').innerJoin('staff_users as u', 'u.id', 'm.user_id').select(['u.email', 'u.display_name']).where('m.tenant_id', '=', tenantId).where('m.role', '=', 'owner').limit(1).executeTakeFirst(),
          trx.selectFrom('billing_payments as p').innerJoin('plans as pl', 'pl.code', 'p.plan_code').select(['p.id', 'p.kind', 'p.plan_code', 'pl.name_ar', 'p.interval', 'p.amount_egp', 'p.status', 'p.method', 'p.error', 'p.created_at', 'p.paid_at']).where('p.tenant_id', '=', tenantId).orderBy('p.created_at', 'desc').limit(20).execute(),
          trx.selectFrom('billing_events').select(['type', 'created_at']).where('tenant_id', '=', tenantId).orderBy('created_at', 'desc').limit(30).execute(),
          trx.selectFrom('onboarding_milestones').select(['key', 'reached_at']).where('tenant_id', '=', tenantId).execute(),
          trx.selectFrom('referral_rewards').select(['id', 'referrer_tenant_id', 'referred_tenant_id', 'source', 'status', 'months']).where((eb) => eb.or([eb('referrer_tenant_id', '=', tenantId), eb('referred_tenant_id', '=', tenantId)])).execute(),
          trx.selectFrom('students').select((eb) => eb.fn.countAll<string>().as('n')).where('tenant_id', '=', tenantId).where('status', '=', 'active').where('deleted_at', 'is', null).executeTakeFirst(),
          trx.selectFrom('memberships').select((eb) => eb.fn.countAll<string>().as('n')).where('tenant_id', '=', tenantId).where('status', '=', 'active').where('role', 'in', ['assistant', 'supervisor', 'cashier']).executeTakeFirst(),
        ]);
        return {
          id: t.id, slug: t.slug, name: t.display_name, status: t.status, createdAt: t.created_at.toISOString(),
          referralCode: t.referral_code, referredByTenantId: t.referred_by_tenant_id, referralSource: t.referral_source,
          owner: owner ? { email: owner.email, name: owner.display_name } : null,
          subscription: sub && {
            planCode: sub.plan_code, planName: sub.name_ar, limits: { maxStudents: sub.max_students, maxAssistants: sub.max_assistants }, interval: sub.interval, priceEgp: sub.price_egp, status: sub.status, trialEndsAt: iso(sub.trial_ends_at),
            currentPeriodEnd: iso(sub.current_period_end), pastDueSince: iso(sub.past_due_since), autoRenew: sub.auto_renew,
            cancelAtPeriodEnd: sub.cancel_at_period_end, creditMonths: sub.credit_months, paymentMethod: sub.payment_method,
          },
          usage: { students: Number(students?.n ?? 0), assistants: Number(assistants?.n ?? 0) },
          payments: payments.map((p) => ({ id: p.id, kind: p.kind, planCode: p.plan_code, planName: p.name_ar, interval: p.interval, amountEgp: p.amount_egp, status: p.status, method: p.method, error: p.error, createdAt: p.created_at.toISOString(), paidAt: iso(p.paid_at) })),
          events: events.map((e) => ({ type: e.type, at: e.created_at.toISOString() })),
          milestones: milestones.map((m) => ({ key: m.key, reachedAt: m.reached_at.toISOString() })),
          referrals: rewards.map((r) => ({ id: r.id, referrerTenantId: r.referrer_tenant_id, referredTenantId: r.referred_tenant_id, source: r.source, status: r.status, months: r.months })),
        };
      },
      { tenantId },
    );
  }

  mrrSubscriptions(): Promise<MrrSub[]> {
    return withPlatform(this.db, async (trx) => {
      const rows = await trx.selectFrom('subscriptions').select(['status', 'interval', 'price_egp']).execute();
      return rows.map((r) => ({ status: r.status, interval: r.interval, priceEgp: r.price_egp }));
    });
  }

  mrrEvents(from: Date, to: Date): Promise<MrrEvent[]> {
    return withPlatform(this.db, async (trx) => {
      const rows = await sql<{ before: string; after: string }>`
        select payload->>'mrrBefore' as before, payload->>'mrrAfter' as after
        from billing_events
        where created_at >= ${from} and created_at < ${to} and payload->>'mrrAfter' is not null and payload->>'mrrBefore' is not null`.execute(trx);
      return rows.rows.map((r) => ({ mrrBefore: BigInt(r.before), mrrAfter: BigInt(r.after) }));
    });
  }

  funnelRows(from: Date, to: Date): Promise<FunnelRow[]> {
    return withPlatform(this.db, async (trx) => {
      const rows = await sql<{ id: string; created_at: Date; milestones: string[] | null; first_paid_at: Date | null }>`
        select t.id, t.created_at,
          (select array_agg(m.key) from onboarding_milestones m where m.tenant_id = t.id) as milestones,
          (select min(p.paid_at) from billing_payments p where p.tenant_id = t.id and p.status = 'success') as first_paid_at
        from tenants t
        where t.created_at >= ${from} and t.created_at < ${to}
        order by t.created_at`.execute(trx);
      return rows.rows.map((r) => ({ tenantId: r.id, createdAt: r.created_at, milestones: r.milestones ?? [], firstPaidAt: r.first_paid_at }));
    });
  }

  listReferrals(q: { status?: string; limit: number }): Promise<unknown[]> {
    return withPlatform(this.db, async (trx) => {
      const rows = await sql<{
        id: string; referrer_tenant_id: string; referrer_name: string; referred_tenant_id: string; referred_name: string;
        source: string; status: string; months: number; granted_at: Date | null; created_at: Date; resolution: string | null;
      }>`
        select r.id, r.referrer_tenant_id, a.display_name as referrer_name, r.referred_tenant_id, b.display_name as referred_name,
          r.source, r.status, r.months, r.granted_at, r.created_at,
          (select e.payload->>'decision' from billing_events e where e.provider_event_id = 'referral_resolved:' || r.id::text) as resolution
        from referral_rewards r
        join tenants a on a.id = r.referrer_tenant_id
        join tenants b on b.id = r.referred_tenant_id
        where (${q.status ?? null}::text is null or r.status = ${q.status ?? null})
        order by r.created_at desc
        limit ${q.limit}`.execute(trx);
      return rows.rows.map((r) => ({
        id: r.id, referrerTenantId: r.referrer_tenant_id, referrerName: r.referrer_name, referredTenantId: r.referred_tenant_id, referredName: r.referred_name,
        source: r.source, status: r.status, months: r.months, grantedAt: iso(r.granted_at), createdAt: r.created_at.toISOString(), resolution: r.resolution,
      }));
    });
  }

  listPayments(q: { status?: string; tenantId?: string; limit: number }): Promise<unknown[]> {
    return withPlatform(this.db, async (trx) => {
      let query = trx
        .selectFrom('billing_payments as p')
        .innerJoin('tenants as t', 't.id', 'p.tenant_id')
        .innerJoin('plans as pl', 'pl.code', 'p.plan_code')
        .select(['p.id', 'p.tenant_id', 't.display_name', 'p.kind', 'p.plan_code', 'pl.name_ar', 'p.interval', 'p.amount_egp', 'p.status', 'p.method', 'p.error', 'p.provider_order_id', 'p.created_at', 'p.paid_at'])
        .orderBy('p.created_at', 'desc')
        .limit(q.limit);
      if (q.status) query = query.where('p.status', '=', q.status as 'pending');
      if (q.tenantId) query = query.where('p.tenant_id', '=', q.tenantId);
      const rows = await query.execute();
      return rows.map((p) => ({
        id: p.id, tenantId: p.tenant_id, tenantName: p.display_name, kind: p.kind, planCode: p.plan_code, planName: p.name_ar, interval: p.interval, amountEgp: p.amount_egp,
        status: p.status, method: p.method, error: p.error, providerOrderId: p.provider_order_id, createdAt: p.created_at.toISOString(), paidAt: iso(p.paid_at),
      }));
    });
  }

  listDue(days: number): Promise<unknown[]> {
    return withPlatform(this.db, async (trx) => {
      const { rows } = await sql<{
        id: string; display_name: string; slug: string | null; status: string; plan_code: string; plan_name: string; interval: string; price_egp: string; ends_at: Date;
        honorific: string | null; email: string | null; phone: string | null; contacted_at: Date | null;
      }>`
        select t.id, t.display_name, t.slug, s.status, s.plan_code, pl.name_ar as plan_name, s.interval, s.price_egp,
          case when s.status = 'trial' then s.trial_ends_at else s.current_period_end end as ends_at,
          o.honorific, o.email, o.phone, o.contacted_at
        from subscriptions s
        join tenants t on t.id = s.tenant_id
        join plans pl on pl.code = s.plan_code
        left join lateral admin_owner(t.id) o on true
        where (s.status = 'trial' and s.trial_ends_at <= now() + make_interval(days => ${days}))
           or (s.status in ('active', 'past_due') and s.current_period_end <= now() + make_interval(days => ${days}))
        order by ends_at, t.id
        limit 200`.execute(trx);
      return rows.map((r) => ({
        tenantId: r.id, tenantName: r.display_name, slug: r.slug, status: r.status, planCode: r.plan_code, planName: r.plan_name, interval: r.interval, priceEgp: r.price_egp, endsAt: r.ends_at.toISOString(),
        honorific: r.honorific, ownerEmail: r.email, ownerPhone: r.phone, contactedAt: iso(r.contacted_at),
      }));
    });
  }
}
