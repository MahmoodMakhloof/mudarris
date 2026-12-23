import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql } from 'kysely';
import { newId } from '../common/ids';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withPlatform } from '../tenancy/with-platform';
import { withTenant } from '../tenancy/with-tenant';
import type { BillingInterval, PlanCode } from './plans';
import type { PayMethod } from './payment-gateway';
import type { Trx } from './subscription.service';

export interface PaymentRow {
  id: string;
  tenantId: string;
  subscriptionId: string;
  kind: 'initial' | 'renewal' | 'upgrade';
  planCode: PlanCode;
  interval: BillingInterval;
  amountEgp: string;
  status: 'pending' | 'success' | 'failed' | 'refunded';
  providerOrderId: string | null;
  providerTxnId: string | null;
  createdAt: Date;
  /** The hosted checkout URL kept in `raw` while the payment is pending (so a double tap returns the same link). */
  checkoutUrl: string | null;
}

export interface PaymentPatch {
  status?: 'pending' | 'success' | 'failed';
  method?: PayMethod | null;
  providerOrderId?: string | null;
  providerTxnId?: string | null;
  error?: string | null;
  raw?: object | null;
  paidAt?: Date | null;
}

export interface PendingCard {
  eventId: string;
  token: string; // encrypted
  last4: string;
  brand: string;
  fingerprint: string;
}

/** Persistence port for checkout and the webhook. Kysely implementation below; tests use an in-memory one. */
export interface BillingStore {
  /**
   * Normal RLS tenant context (no platform bypass) for tenant-facing request paths: the JWT tenant can only see its own rows even if a
   * query forgets a tenant_id filter. The billing tables' policies admit it (tenant_or_platform), and the summary change feed
   * needs only app.tenant_id, so SubscriptionService writers work here too.
   */
  tenant<T>(tenantId: string, fn: (trx: Trx) => Promise<T>): Promise<T>;
  /** Plain transaction with no tenant and no platform flag, for public reference data (the plans catalogue). */
  anon<T>(fn: (trx: Trx) => Promise<T>): Promise<T>;
  /** Platform transaction (verified webhook / job context). */
  platform<T>(fn: (trx: Trx) => Promise<T>): Promise<T>;
  /** Platform transaction scoped to a server-resolved tenant. Webhook, jobs and admin only: never from a tenant request path. */
  forTenant<T>(tenantId: string, fn: (trx: Trx) => Promise<T>): Promise<T>;
  /** Per-tenant advisory transaction lock serialising checkout (released at commit). */
  lockCheckout(trx: Trx, tenantId: string): Promise<void>;
  findPayment(trx: Trx, id: string, lock: boolean): Promise<PaymentRow | null>;
  findPaymentByOrder(trx: Trx, providerOrderId: string): Promise<PaymentRow | null>;
  findRecentPending(trx: Trx, q: { tenantId: string; planCode: PlanCode; interval: BillingInterval; kind: PaymentRow['kind']; since: Date }): Promise<PaymentRow | null>;
  insertPayment(trx: Trx, p: Omit<PaymentRow, 'createdAt' | 'status' | 'providerOrderId' | 'providerTxnId'>): Promise<void>;
  updatePayment(trx: Trx, id: string, patch: PaymentPatch): Promise<void>;
  subscriptionId(trx: Trx, tenantId: string): Promise<string | null>;
  /** The payload of the event recorded under this `provider_event_id`, or null. */
  eventPayload(trx: Trx, providerEventId: string): Promise<Record<string, unknown> | null>;
  /** Job candidates: tenants whose subscription may need an action at `now` (a superset; the job applies dueAction). */
  listDueTenants(trx: Trx, now: Date): Promise<string[]>;
  /** The tenant's active saved card (encrypted token), or null. */
  activeCard(trx: Trx, tenantId: string): Promise<{ token: string; last4: string } | null>;
  hasSuccessfulPayment(trx: Trx, tenantId: string): Promise<boolean>;
  /** Pending payments created in (after, before], oldest first. */
  listPending(trx: Trx, q: { after: Date; before: Date; limit: number; notCheckedSince: Date }): Promise<PaymentRow[]>;
  /** Creation time of the oldest renewal payment still pending with a `charge:` provider order (a token charge of unknown outcome; never ages out), or null. */
  oldestInFlightCharge(trx: Trx, tenantId: string): Promise<Date | null>;
  ownerEmail(trx: Trx, tenantId: string): Promise<string | null>;
  /** Returns the new event id, or null when providerEventId already exists (idempotency gate). */
  insertEvent(trx: Trx, e: { tenantId: string | null; type: string; providerEventId?: string; payload: object }): Promise<string | null>;
  findPendingCard(trx: Trx, q: { providerOrderId: string | null; paymentId: string }): Promise<PendingCard | null>;
  /** Deactivates the tenant's other active cards; no-op when the same card is already active. Returns whether stored. */
  saveCard(trx: Trx, c: { tenantId: string; subscriptionId: string; token: string; last4: string; brand: string; fingerprint: string }): Promise<boolean>;
}

export const BILLING_STORE = Symbol('BILLING_STORE');

@Injectable()
export class KyselyBillingStore implements BillingStore {
  constructor(@Inject(KYSELY) private readonly db: Kysely<DB>) {}

  tenant<T>(tenantId: string, fn: (trx: Trx) => Promise<T>): Promise<T> {
    return withTenant(this.db, tenantId, fn);
  }

  anon<T>(fn: (trx: Trx) => Promise<T>): Promise<T> {
    return this.db.transaction().execute(fn);
  }

  platform<T>(fn: (trx: Trx) => Promise<T>): Promise<T> {
    return withPlatform(this.db, fn);
  }

  forTenant<T>(tenantId: string, fn: (trx: Trx) => Promise<T>): Promise<T> {
    return withPlatform(this.db, fn, { tenantId });
  }

  private map(r: {
    id: string; tenant_id: string; subscription_id: string; kind: PaymentRow['kind']; plan_code: PlanCode; interval: BillingInterval;
    amount_egp: string; status: PaymentRow['status']; provider_order_id: string | null; provider_txn_id: string | null; created_at: Date; raw: unknown;
  }): PaymentRow {
    const raw = r.raw as { checkout_url?: unknown } | null;
    return {
      id: r.id, tenantId: r.tenant_id, subscriptionId: r.subscription_id, kind: r.kind, planCode: r.plan_code, interval: r.interval,
      amountEgp: r.amount_egp, status: r.status, providerOrderId: r.provider_order_id, providerTxnId: r.provider_txn_id,
      createdAt: r.created_at, checkoutUrl: typeof raw?.checkout_url === 'string' ? raw.checkout_url : null,
    };
  }

  async lockCheckout(trx: Trx, tenantId: string): Promise<void> {
    await sql`select pg_advisory_xact_lock(hashtext(${'billing_checkout:' + tenantId}))`.execute(trx);
  }

  async findPayment(trx: Trx, id: string, lock: boolean): Promise<PaymentRow | null> {
    let q = trx.selectFrom('billing_payments').selectAll().where('id', '=', id);
    if (lock) q = q.forUpdate();
    const r = await q.executeTakeFirst();
    return r ? this.map(r) : null;
  }

  async findPaymentByOrder(trx: Trx, providerOrderId: string): Promise<PaymentRow | null> {
    const r = await trx.selectFrom('billing_payments').selectAll().where('provider_order_id', '=', providerOrderId).orderBy('created_at', 'desc').limit(1).executeTakeFirst();
    return r ? this.map(r) : null;
  }

  async findRecentPending(trx: Trx, q: { tenantId: string; planCode: PlanCode; interval: BillingInterval; kind: PaymentRow['kind']; since: Date }): Promise<PaymentRow | null> {
    const r = await trx
      .selectFrom('billing_payments')
      .selectAll()
      .where('tenant_id', '=', q.tenantId)
      .where('plan_code', '=', q.planCode)
      .where('interval', '=', q.interval)
      .where('kind', '=', q.kind)
      .where('status', '=', 'pending')
      .where('created_at', '>=', q.since)
      .orderBy('created_at', 'desc')
      .limit(1)
      .executeTakeFirst();
    return r ? this.map(r) : null;
  }

  async insertPayment(trx: Trx, p: Omit<PaymentRow, 'createdAt' | 'status' | 'providerOrderId' | 'providerTxnId'>): Promise<void> {
    await trx
      .insertInto('billing_payments')
      .values({
        id: p.id, tenant_id: p.tenantId, subscription_id: p.subscriptionId, kind: p.kind, plan_code: p.planCode, interval: p.interval,
        amount_egp: p.amountEgp, raw: p.checkoutUrl ? JSON.stringify({ checkout_url: p.checkoutUrl }) : null,
      })
      .execute();
  }

  async updatePayment(trx: Trx, id: string, patch: PaymentPatch): Promise<void> {
    const set: Record<string, unknown> = {};
    if (patch.status !== undefined) set.status = patch.status;
    if (patch.method !== undefined) set.method = patch.method;
    if (patch.providerOrderId !== undefined) set.provider_order_id = patch.providerOrderId;
    if (patch.providerTxnId !== undefined) set.provider_txn_id = patch.providerTxnId;
    if (patch.error !== undefined) set.error = patch.error;
    if (patch.raw !== undefined) set.raw = patch.raw === null ? null : JSON.stringify(patch.raw);
    if (patch.paidAt !== undefined) set.paid_at = patch.paidAt;
    if (Object.keys(set).length === 0) return;
    await trx.updateTable('billing_payments').set(set).where('id', '=', id).execute();
  }

  async subscriptionId(trx: Trx, tenantId: string): Promise<string | null> {
    const r = await trx.selectFrom('subscriptions').select('id').where('tenant_id', '=', tenantId).executeTakeFirst();
    return r?.id ?? null;
  }

  async listDueTenants(trx: Trx, now: Date): Promise<string[]> {
    const horizon = new Date(now.getTime() + 4 * 86_400_000);
    const rows = await trx
      .selectFrom('subscriptions')
      .select('tenant_id')
      .where((eb) =>
        eb.or([
          eb.and([eb('status', '=', 'trial'), eb('trial_ends_at', '<=', now)]),
          eb.and([eb('status', '=', 'active'), eb('current_period_end', '<=', horizon)]),
          eb('status', '=', 'past_due'),
        ]),
      )
      .execute();
    return rows.map((r) => r.tenant_id);
  }

  async activeCard(trx: Trx, tenantId: string): Promise<{ token: string; last4: string } | null> {
    const r = await trx
      .selectFrom('billing_cards')
      .select(['provider_token', 'last4'])
      .where('tenant_id', '=', tenantId)
      .where('is_active', '=', true)
      .orderBy('created_at', 'desc')
      .limit(1)
      .executeTakeFirst();
    return r ? { token: r.provider_token, last4: r.last4 } : null;
  }

  async hasSuccessfulPayment(trx: Trx, tenantId: string): Promise<boolean> {
    const r = await trx.selectFrom('billing_payments').select('id').where('tenant_id', '=', tenantId).where('status', '=', 'success').limit(1).executeTakeFirst();
    return !!r;
  }

  async oldestInFlightCharge(trx: Trx, tenantId: string): Promise<Date | null> {
    const r = await trx
      .selectFrom('billing_payments')
      .select('created_at')
      .where('tenant_id', '=', tenantId)
      .where('kind', '=', 'renewal')
      .where('status', '=', 'pending')
      .where('provider_order_id', 'like', 'charge:%')
      .orderBy('created_at', 'asc')
      .limit(1)
      .executeTakeFirst();
    return r?.created_at ?? null;
  }

  async listPending(trx: Trx, q: { after: Date; before: Date; limit: number; notCheckedSince: Date }): Promise<PaymentRow[]> {
    const rows = await trx
      .selectFrom('billing_payments')
      .selectAll()
      .where('status', '=', 'pending')
      // Rows the gateway already answered "unknown" for within the last hour are skipped, so they cannot starve newer ones.
      .where(sql<boolean>`not exists (select 1 from billing_events e where e.type = 'reconcile_checked' and e.payload->>'paymentId' = billing_payments.id::text and e.created_at > ${q.notCheckedSince})`)
      .where('created_at', '>', q.after)
      .where('created_at', '<', q.before)
      .orderBy('created_at', 'asc')
      .limit(q.limit)
      .execute();
    return rows.map((r) => this.map(r));
  }

  async ownerEmail(trx: Trx, tenantId: string): Promise<string | null> {
    const r = await trx
      .selectFrom('memberships as m')
      .innerJoin('staff_users as u', 'u.id', 'm.user_id')
      .select('u.email')
      .where('m.tenant_id', '=', tenantId)
      .where('m.role', '=', 'owner')
      .limit(1)
      .executeTakeFirst();
    return r?.email ?? null;
  }

  async insertEvent(trx: Trx, e: { tenantId: string | null; type: string; providerEventId?: string; payload: object }): Promise<string | null> {
    const id = newId();
    const r = await trx
      .insertInto('billing_events')
      .values({ id, tenant_id: e.tenantId, type: e.type, provider_event_id: e.providerEventId ?? null, payload: JSON.stringify(e.payload) })
      .onConflict((oc) => oc.column('provider_event_id').where('provider_event_id', 'is not', null).doNothing())
      .returning('id')
      .executeTakeFirst();
    return r?.id ?? null;
  }

  async eventPayload(trx: Trx, providerEventId: string): Promise<Record<string, unknown> | null> {
    const r = await trx.selectFrom('billing_events').select('payload').where('provider_event_id', '=', providerEventId).executeTakeFirst();
    return r ? (r.payload as Record<string, unknown>) : null;
  }

  async findPendingCard(trx: Trx, q: { providerOrderId: string | null; paymentId: string }): Promise<PendingCard | null> {
    const r = await sql<{ id: string; payload: { token: string; last4: string; brand: string; fingerprint: string } }>`
      select e.id, e.payload from billing_events e
      where e.type = 'card_token_pending'
        and ((${q.providerOrderId}::text is not null and e.payload->>'orderId' = ${q.providerOrderId}::text)
             or e.payload->>'paymentId' = ${q.paymentId}::text)
        and not exists (select 1 from billing_events a where a.type = 'card_token_attached' and a.payload->>'pendingId' = e.id::text)
      order by e.created_at desc, e.id desc
      limit 1`.execute(trx);
    const row = r.rows[0];
    return row ? { eventId: row.id, ...row.payload } : null;
  }

  async saveCard(trx: Trx, c: { tenantId: string; subscriptionId: string; token: string; last4: string; brand: string; fingerprint: string }): Promise<boolean> {
    const same = await trx
      .selectFrom('billing_cards')
      .select('id')
      .where('tenant_id', '=', c.tenantId)
      .where('is_active', '=', true)
      .where('last4', '=', c.last4)
      .where('fingerprint_hash', '=', c.fingerprint)
      .executeTakeFirst();
    if (same) return false;
    await trx.updateTable('billing_cards').set({ is_active: false }).where('tenant_id', '=', c.tenantId).where('is_active', '=', true).execute();
    await trx
      .insertInto('billing_cards')
      .values({ id: newId(), tenant_id: c.tenantId, subscription_id: c.subscriptionId, provider_token: c.token, last4: c.last4, brand: c.brand, fingerprint_hash: c.fingerprint })
      .execute();
    return true;
  }
}
