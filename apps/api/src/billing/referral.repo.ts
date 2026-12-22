import { Kysely, sql } from 'kysely';
import { newId } from '../common/ids';
import type { DB } from '../db/schema';
import { withPlatform } from '../tenancy/with-platform';
import { withTenant } from '../tenancy/with-tenant';
import type { Trx } from './subscription.service';

export type RefSource = 'teacher' | 'family' | 'page';
export type RewardStatus = 'pending' | 'granted' | 'held_fraud' | 'capped';

export interface RewardRow {
  id: string;
  referrerTenantId: string;
  referredTenantId: string;
  source: RefSource;
  status: RewardStatus;
  months: number;
  triggerPaymentId: string | null;
  grantedAt: Date | null;
  createdAt: Date;
}

export interface Attribution { referredByTenantId: string | null; source: RefSource | null; signupRef: string | null }

/** Persistence port for referral attribution and rewards. Kysely implementation below; tests use an in-memory one. */
export interface ReferralRepo {
  /** Platform transaction (verified webhook / job / signup resolution). Server code only. */
  platform<T>(fn: (trx: Trx) => Promise<T>): Promise<T>;
  /** Transaction in one tenant's RLS context (a referrer reading its own ledger). */
  tenant<T>(tenantId: string, fn: (trx: Trx) => Promise<T>): Promise<T>;
  /** Switches the transaction's RLS tenant context (platform transactions that touch several tenants' RLS tables). */
  asTenant(trx: Trx, tenantId: string): Promise<void>;
  tenantByReferralCode(trx: Trx, code: string): Promise<string | null>;
  tenantByFamilyCode(trx: Trx, code: string): Promise<string | null>;
  attribution(trx: Trx, tenantId: string): Promise<Attribution | null>;
  /** One guarded write: only while no attribution column is set yet. Returns whether it wrote. */
  setAttribution(trx: Trx, tenantId: string, a: { referredByTenantId: string | null; source: RefSource | null; signupRef: string | null }): Promise<boolean>;
  codes(trx: Trx, tenantId: string): Promise<{ referralCode: string | null; familyCode: string | null }>;
  payment(trx: Trx, paymentId: string): Promise<{ tenantId: string; status: string } | null>;
  /** The tenant's earliest successful payment (by paid_at, then created_at, then id), or null. */
  firstSuccessPaymentId(trx: Trx, tenantId: string): Promise<string | null>;
  /** Inserts a pending reward; false when the referred tenant already has one (UNIQUE referred_tenant_id). */
  insertPending(trx: Trx, r: { referrerTenantId: string; referredTenantId: string; source: RefSource; triggerPaymentId: string }): Promise<boolean>;
  rewardByReferred(trx: Trx, referredTenantId: string): Promise<RewardRow | null>;
  /** Reloads a reward with a row lock. */
  lockReward(trx: Trx, rewardId: string): Promise<RewardRow | null>;
  /** Serialises reward decisions per referrer (released at commit). */
  lockReferrer(trx: Trx, referrerTenantId: string): Promise<void>;
  /** Earliest granted_at among the referrer's granted rewards. */
  firstGrantedAt(trx: Trx, referrerTenantId: string): Promise<Date | null>;
  grantedMonthsSince(trx: Trx, referrerTenantId: string, since: Date): Promise<number>;
  /** Lower-cased owner emails and canonical-able contact phone of a tenant (needs the tenant's RLS context; sets it). */
  ownerContact(trx: Trx, tenantId: string): Promise<{ emails: string[]; phone: string | null }>;
  fingerprints(trx: Trx, tenantId: string): Promise<string[]>;
  updateReward(trx: Trx, rewardId: string, patch: { status: RewardStatus; months: number; grantedAt: Date | null }): Promise<void>;
  /** Pending rewards, oldest first. */
  listPending(trx: Trx, limit: number): Promise<RewardRow[]>;
  /** Successful first payments of referred tenants that have no reward row at all (the hook never got to insert one). */
  listUnrewarded(trx: Trx, limit: number): Promise<string[]>;
  rewardsOf(trx: Trx, referrerTenantId: string, limit: number): Promise<RewardRow[]>;
  /** Admin resolution gate: records the decision once per reward (billing_events, unique provider_event_id). False when already resolved. */
  claimResolution(trx: Trx, r: { id: string; referrerTenantId: string }, decision: 'grant' | 'reject'): Promise<boolean>;
  /** Append-only audit row (billing_events). */
  insertEvent(trx: Trx, e: { tenantId: string; type: string; payload: object }): Promise<void>;
}

type RewardDb = {
  id: string; referrer_tenant_id: string; referred_tenant_id: string; source: RefSource; status: RewardStatus;
  months: number; trigger_payment_id: string | null; granted_at: Date | null; created_at: Date;
};
const mapReward = (r: RewardDb): RewardRow => ({
  id: r.id, referrerTenantId: r.referrer_tenant_id, referredTenantId: r.referred_tenant_id, source: r.source, status: r.status,
  months: r.months, triggerPaymentId: r.trigger_payment_id, grantedAt: r.granted_at, createdAt: r.created_at,
});

export class KyselyReferralRepo implements ReferralRepo {
  constructor(private readonly db: Kysely<DB>) {}

  platform<T>(fn: (trx: Trx) => Promise<T>): Promise<T> {
    return withPlatform(this.db, fn);
  }
  tenant<T>(tenantId: string, fn: (trx: Trx) => Promise<T>): Promise<T> {
    return withTenant(this.db, tenantId, fn);
  }
  async asTenant(trx: Trx, tenantId: string): Promise<void> {
    await sql`select set_config('app.tenant_id', ${tenantId}, true)`.execute(trx);
  }

  async tenantByReferralCode(trx: Trx, code: string): Promise<string | null> {
    const r = await trx.selectFrom('tenants').select('id').where('referral_code', '=', code).executeTakeFirst();
    return r?.id ?? null;
  }
  async tenantByFamilyCode(trx: Trx, code: string): Promise<string | null> {
    const r = await trx.selectFrom('family_invite_links').select('tenant_id').where('code', '=', code).executeTakeFirst();
    return r?.tenant_id ?? null;
  }
  async attribution(trx: Trx, tenantId: string): Promise<Attribution | null> {
    const r = await trx.selectFrom('tenants').select(['referred_by_tenant_id', 'referral_source', 'signup_ref']).where('id', '=', tenantId).executeTakeFirst();
    return r ? { referredByTenantId: r.referred_by_tenant_id, source: r.referral_source, signupRef: r.signup_ref } : null;
  }
  async setAttribution(trx: Trx, tenantId: string, a: { referredByTenantId: string | null; source: RefSource | null; signupRef: string | null }): Promise<boolean> {
    const r = await trx
      .updateTable('tenants')
      .set({ referred_by_tenant_id: a.referredByTenantId, referral_source: a.source, signup_ref: a.signupRef })
      .where('id', '=', tenantId)
      .where('referred_by_tenant_id', 'is', null)
      .where('referral_source', 'is', null)
      .where('signup_ref', 'is', null)
      .executeTakeFirst();
    return Number(r.numUpdatedRows) > 0;
  }
  async codes(trx: Trx, tenantId: string) {
    const t = await trx.selectFrom('tenants').select('referral_code').where('id', '=', tenantId).executeTakeFirst();
    const f = await trx.selectFrom('family_invite_links').select('code').where('tenant_id', '=', tenantId).executeTakeFirst();
    return { referralCode: t?.referral_code ?? null, familyCode: f?.code ?? null };
  }
  async payment(trx: Trx, paymentId: string) {
    const r = await trx.selectFrom('billing_payments').select(['tenant_id', 'status']).where('id', '=', paymentId).executeTakeFirst();
    return r ? { tenantId: r.tenant_id, status: r.status } : null;
  }
  async firstSuccessPaymentId(trx: Trx, tenantId: string): Promise<string | null> {
    const r = await trx
      .selectFrom('billing_payments')
      .select('id')
      .where('tenant_id', '=', tenantId)
      .where('status', '=', 'success')
      .orderBy('paid_at', 'asc')
      .orderBy('created_at', 'asc')
      .orderBy('id', 'asc')
      .limit(1)
      .executeTakeFirst();
    return r?.id ?? null;
  }
  async insertPending(trx: Trx, r: { referrerTenantId: string; referredTenantId: string; source: RefSource; triggerPaymentId: string }): Promise<boolean> {
    const row = await trx
      .insertInto('referral_rewards')
      .values({ id: newId(), referrer_tenant_id: r.referrerTenantId, referred_tenant_id: r.referredTenantId, source: r.source, trigger_payment_id: r.triggerPaymentId })
      .onConflict((oc) => oc.column('referred_tenant_id').doNothing())
      .returning('id')
      .executeTakeFirst();
    return !!row;
  }
  async rewardByReferred(trx: Trx, referredTenantId: string): Promise<RewardRow | null> {
    const r = await trx.selectFrom('referral_rewards').selectAll().where('referred_tenant_id', '=', referredTenantId).executeTakeFirst();
    return r ? mapReward(r as RewardDb) : null;
  }
  async lockReward(trx: Trx, rewardId: string): Promise<RewardRow | null> {
    const r = await trx.selectFrom('referral_rewards').selectAll().where('id', '=', rewardId).forUpdate().executeTakeFirst();
    return r ? mapReward(r as RewardDb) : null;
  }
  async lockReferrer(trx: Trx, referrerTenantId: string): Promise<void> {
    await sql`select pg_advisory_xact_lock(hashtext(${'referral_referrer:' + referrerTenantId}))`.execute(trx);
  }
  async firstGrantedAt(trx: Trx, referrerTenantId: string): Promise<Date | null> {
    const r = await trx
      .selectFrom('referral_rewards')
      .select((eb) => eb.fn.min('granted_at').as('first'))
      .where('referrer_tenant_id', '=', referrerTenantId)
      .where('status', '=', 'granted')
      .executeTakeFirst();
    return r?.first ?? null;
  }
  async grantedMonthsSince(trx: Trx, referrerTenantId: string, since: Date): Promise<number> {
    const r = await trx
      .selectFrom('referral_rewards')
      .select((eb) => eb.fn.coalesce(eb.fn.sum<string>('months'), sql<string>`0`).as('m'))
      .where('referrer_tenant_id', '=', referrerTenantId)
      .where('status', '=', 'granted')
      .where('granted_at', '>=', since)
      .executeTakeFirst();
    return Number(r?.m ?? 0);
  }
  async ownerContact(trx: Trx, tenantId: string): Promise<{ emails: string[]; phone: string | null }> {
    await this.asTenant(trx, tenantId);
    const owners = await trx
      .selectFrom('memberships')
      .innerJoin('staff_users', 'staff_users.id', 'memberships.user_id')
      .select('staff_users.email')
      .where('memberships.tenant_id', '=', tenantId)
      .where('memberships.role', '=', 'owner')
      .execute();
    const p = await trx.selectFrom('teacher_profiles').select('contact_phone').where('tenant_id', '=', tenantId).executeTakeFirst();
    return { emails: owners.map((o) => o.email), phone: p?.contact_phone ?? null };
  }
  async fingerprints(trx: Trx, tenantId: string): Promise<string[]> {
    const rows = await trx.selectFrom('billing_cards').select('fingerprint_hash').where('tenant_id', '=', tenantId).execute();
    return rows.map((r) => r.fingerprint_hash).filter((f): f is string => !!f);
  }
  async updateReward(trx: Trx, rewardId: string, patch: { status: RewardStatus; months: number; grantedAt: Date | null }): Promise<void> {
    await trx.updateTable('referral_rewards').set({ status: patch.status, months: patch.months, granted_at: patch.grantedAt }).where('id', '=', rewardId).execute();
  }
  async listPending(trx: Trx, limit: number): Promise<RewardRow[]> {
    const rows = await trx.selectFrom('referral_rewards').selectAll().where('status', '=', 'pending').orderBy('created_at', 'asc').limit(limit).execute();
    return rows.map((r) => mapReward(r as RewardDb));
  }
  async listUnrewarded(trx: Trx, limit: number): Promise<string[]> {
    const rows = await sql<{ id: string }>`
      select distinct on (p.tenant_id) p.id
      from billing_payments p
      join tenants t on t.id = p.tenant_id
      where p.status = 'success'
        and t.referred_by_tenant_id is not null
        and not exists (select 1 from referral_rewards r where r.referred_tenant_id = p.tenant_id)
      order by p.tenant_id, p.paid_at asc nulls last, p.created_at asc, p.id asc
      limit ${limit}`.execute(trx);
    return rows.rows.map((r) => r.id);
  }
  async rewardsOf(trx: Trx, referrerTenantId: string, limit: number): Promise<RewardRow[]> {
    const rows = await trx.selectFrom('referral_rewards').selectAll().where('referrer_tenant_id', '=', referrerTenantId).orderBy('created_at', 'desc').limit(limit).execute();
    return rows.map((r) => mapReward(r as RewardDb));
  }

  async insertEvent(trx: Trx, e: { tenantId: string; type: string; payload: object }): Promise<void> {
    await trx.insertInto('billing_events').values({ id: newId(), tenant_id: e.tenantId, type: e.type, payload: JSON.stringify(e.payload) }).execute();
  }

  async claimResolution(trx: Trx, r: { id: string; referrerTenantId: string }, decision: 'grant' | 'reject'): Promise<boolean> {
    const row = await trx
      .insertInto('billing_events')
      .values({ id: newId(), tenant_id: r.referrerTenantId, type: 'referral_resolved', provider_event_id: `referral_resolved:${r.id}`, payload: JSON.stringify({ rewardId: r.id, decision }) })
      // The unique index on provider_event_id is partial (WHERE provider_event_id IS NOT NULL): Postgres only
      // accepts it as the conflict arbiter when the same predicate is repeated here (as billing.store.ts does).
      .onConflict((oc) => oc.column('provider_event_id').where('provider_event_id', 'is not', null).doNothing())
      .returning('id')
      .executeTakeFirst();
    return !!row;
  }
}
