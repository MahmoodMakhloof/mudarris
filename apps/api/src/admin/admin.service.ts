import { Inject, Injectable } from '@nestjs/common';
import { AuditService } from '../audit/audit.service';
import { apiError } from '../common/api-error';
import { isUuid } from '../common/uuid';
import { BILLING_STORE, type BillingStore } from '../billing/billing.store';
import { PAYMENT_GATEWAY, type ParsedTransactionWebhook, type PaymentGateway } from '../billing/payment-gateway';
import { toPiasters } from '../billing/piasters';
import { ReferralService } from '../billing/referral.service';
import { assertPlanFits, paymentKind } from '../billing/plan-change';
import { PLAN_CATALOG, type PlanCatalog } from '../billing/plan-catalog';
import { priceOf, type BillingInterval, type PlanCode } from '../billing/plans';
import { SubscriptionService, USAGE_COUNTER, type UsageCounter } from '../billing/subscription.service';
import { WebhookService } from '../billing/webhook.service';

export type ReconcileResolution = 'failed' | 'success';

export interface ReconcileOutcome {
  /** noop: payment was not pending. applied: settled (by the gateway's answer or the explicit resolution). unknown: gateway has no record and no resolution was given. */
  outcome: 'noop' | 'applied' | 'unknown';
  paymentStatus: string;
  source?: 'gateway' | 'admin';
  webhook?: 'processed' | 'duplicate' | 'rejected';
}

export function mustHaveReason(reason: unknown): string {
  if (typeof reason !== 'string' || reason.trim() === '') throw apiError(400, 'validation_failed', 'reason: required');
  if (reason.trim().length > 500) throw apiError(400, 'validation_failed', 'reason: at most 500 characters');
  return reason.trim();
}

function mustBeTenantId(id: string): string {
  if (!isUuid(id)) throw apiError(404, 'tenant_not_found');
  return id;
}

export interface RecordPaymentInput {
  /** Chosen by the caller and used as the payment id, so sending the same form twice records one payment. */
  paymentId: string;
  planCode: PlanCode;
  interval: BillingInterval;
  method: 'cash' | 'bank_transfer' | 'instapay' | 'wallet';
  reason: string;
}

/**
 * Admin mutations. Every one writes an `admin.*` audit row in the same transaction as the change (actor type
 * `admin`; the actor id is the signed-in admin, or null for the shared API token, which identifies no person)
 * carrying the reason. Tenant-scoped work runs in
 * `store.forTenant`, so the transaction has the platform bypass AND the tenant context the summary change feed needs.
 */
@Injectable()
export class AdminService {
  constructor(
    @Inject(BILLING_STORE) private readonly store: BillingStore,
    private readonly subs: SubscriptionService,
    private readonly referral: ReferralService,
    private readonly webhook: WebhookService,
    @Inject(PAYMENT_GATEWAY) private readonly gateway: PaymentGateway,
    private readonly audit: AuditService,
    @Inject(USAGE_COUNTER) private readonly usage: UsageCounter,
    @Inject(PLAN_CATALOG) private readonly plans: PlanCatalog,
  ) {}

  async suspend(tenantId: string, reason: string, actorId: string | null = null) {
    reason = mustHaveReason(reason);
    mustBeTenantId(tenantId);
    return this.store.forTenant(tenantId, async (trx) => {
      const before = await this.subs.getForTenant(trx, tenantId);
      const after = await this.subs.suspend(trx, tenantId, 'admin');
      if (after.status !== before.status) {
        await this.audit.record(trx, { tenantId, actorType: 'admin', actorId, action: 'admin.tenant_suspended', entity: 'tenant', entityId: tenantId, data: { reason, from: before.status } });
      }
      return { status: after.status };
    });
  }

  async restore(tenantId: string, reason: string, actorId: string | null = null) {
    reason = mustHaveReason(reason);
    mustBeTenantId(tenantId);
    return this.store.forTenant(tenantId, async (trx) => {
      const before = await this.subs.getForTenant(trx, tenantId);
      const after = await this.subs.restore(trx, tenantId);
      if (after.status !== before.status) {
        await this.audit.record(trx, { tenantId, actorType: 'admin', actorId, action: 'admin.tenant_restored', entity: 'tenant', entityId: tenantId, data: { reason, to: after.status } });
      }
      return { status: after.status };
    });
  }

  /** Rule: see SubscriptionService.extendTrial (trial, or suspended-after-expiry back to trial; anything else 409). `days` is 1..90. */
  async extendTrial(tenantId: string, days: number, reason: string, actorId: string | null = null) {
    mustBeTenantId(tenantId);
    reason = mustHaveReason(reason);
    if (!Number.isInteger(days) || days < 1 || days > 90) throw apiError(400, 'validation_failed', 'days: must be an integer from 1 to 90');
    return this.store.forTenant(tenantId, async (trx) => {
      const before = await this.subs.getForTenant(trx, tenantId);
      const after = await this.subs.extendTrial(trx, tenantId, days);
      await this.audit.record(trx, {
        tenantId, actorType: 'admin', actorId, action: 'admin.trial_extended', entity: 'tenant', entityId: tenantId,
        data: { reason, days, from: before.status, trialEndsAt: after.trialEndsAt!.toISOString() },
      });
      return { status: after.status, trialEndsAt: after.trialEndsAt!.toISOString() };
    });
  }

  /** Free months: extends an active period, otherwise banks them for the next activation (SubscriptionService.applyCredit). Reason is mandatory. */
  async grantMonths(tenantId: string, months: number, reason: string, actorId: string | null = null) {
    mustBeTenantId(tenantId);
    reason = mustHaveReason(reason);
    if (!Number.isInteger(months) || months < 1 || months > 24) throw apiError(400, 'validation_failed', 'months: must be an integer from 1 to 24');
    return this.store.forTenant(tenantId, async (trx) => {
      const after = await this.subs.applyCredit(trx, tenantId, months);
      await this.audit.record(trx, { tenantId, actorType: 'admin', actorId, action: 'admin.months_granted', entity: 'tenant', entityId: tenantId, data: { reason, months } });
      return { status: after.status, creditMonths: after.creditMonths, currentPeriodEnd: after.currentPeriodEnd ? after.currentPeriodEnd.toISOString() : null };
    });
  }

  /**
   * A payment the owner took outside the gateway (cash, a transfer, InstaPay to his own account). Works while
   * payments are closed. It is a normal payment from there on: the plan's list price, the same limits and
   * plan-change rules as checkout, applied by WebhookService.applyTransaction (activation, MRR, referral reward).
   *
   * Two steps, both safe to repeat with the same `paymentId`: the pending row, then its settlement under the
   * txn id `admin:<paymentId>`. A request cut between them leaves a pending payment that a retry (or reconcile
   * with `resolution: 'success'`) finishes; a repeated request after success changes nothing (`noop`).
   */
  async recordPayment(tenantId: string, b: RecordPaymentInput, actorId: string | null = null) {
    mustBeTenantId(tenantId);
    const reason = mustHaveReason(b.reason);
    const payment = await this.store.forTenant(tenantId, async (trx) => {
      await this.store.lockCheckout(trx, tenantId);
      const existing = await this.store.findPayment(trx, b.paymentId, false);
      if (existing) {
        if (existing.tenantId !== tenantId || existing.planCode !== b.planCode || existing.interval !== b.interval) throw apiError(409, 'conflict');
        return existing;
      }
      const state = await this.subs.getForTenant(trx, tenantId);
      const subscriptionId = await this.store.subscriptionId(trx, tenantId);
      if (!subscriptionId) throw apiError(404, 'subscription_not_found');
      // Hidden plans too: a deal with one teacher is a hidden plan the admin records payments on.
      const plan = await this.plans.get(trx, b.planCode);
      assertPlanFits(plan, await this.usage.count(trx, tenantId));
      const kind = paymentKind(state, await this.plans.get(trx, state.planCode), plan, b.interval);
      await this.store.insertPayment(trx, {
        id: b.paymentId, tenantId, subscriptionId, kind, planCode: b.planCode, interval: b.interval, amountEgp: priceOf(plan, b.interval), checkoutUrl: null,
      });
      return (await this.store.findPayment(trx, b.paymentId, false))!;
    });
    let outcome: 'recorded' | 'noop' = 'noop';
    if (payment.status === 'pending') {
      const r = await this.webhook.applyTransaction(
        {
          kind: 'transaction', paymentId: payment.id, providerTxnId: `admin:${payment.id}`, providerOrderId: `admin:${payment.id}`, success: true,
          amountPiasters: toPiasters(payment.amountEgp), currency: 'EGP', method: b.method, cardToken: null, raw: { admin: true, recorded: true },
        },
        undefined,
        (trx) =>
          this.audit.record(trx, {
            tenantId, actorType: 'admin', actorId, action: 'admin.payment_recorded', entity: 'billing_payment', entityId: payment.id,
            data: { reason, method: b.method, planCode: payment.planCode, interval: payment.interval, amountEgp: payment.amountEgp, paymentKind: payment.kind },
          }),
      );
      if (r.status === 'processed') outcome = 'recorded';
    }
    const after = await this.store.forTenant(tenantId, (trx) => this.subs.getForTenant(trx, tenantId));
    return { outcome, paymentId: payment.id, amountEgp: payment.amountEgp, status: after.status, currentPeriodEnd: after.currentPeriodEnd ? after.currentPeriodEnd.toISOString() : null };
  }

  /** held_fraud only; one resolution per reward (409 afterwards). Reason is mandatory. */
  async resolveReferral(rewardId: string, decision: 'grant' | 'reject', reason: string, actorId: string | null = null) {
    reason = mustHaveReason(reason);
    if (!isUuid(rewardId)) throw apiError(404, 'reward_not_found');
    const out = await this.referral.resolveHeld(rewardId, decision, (trx, r) =>
      this.audit.record(trx, {
        tenantId: null, actorType: 'admin', actorId, action: 'admin.referral_resolved', entity: 'referral_reward', entityId: r.id,
        data: { reason, decision, referrerTenantId: r.referrerTenantId, referredTenantId: r.referredTenantId },
      }),
    );
    return { id: rewardId, decision, ...out };
  }

  /**
   * Settles a stuck pending payment (reason mandatory on every path). Order: (1) not pending -> no-op, nothing written. (2) Ask the gateway; if it
   * knows the payment, its answer is applied through WebhookService.applyTransaction (idempotent, amount-checked,
   * hooks) and any `resolution` is ignored. (3) Gateway has no record: without `resolution` the call reports
   * `unknown`; with `{resolution: 'failed'|'success', reason}` the admin's manual finding is applied through the
   * same applyTransaction path as a synthetic transaction (txn id `admin:<paymentId>`), so a success activates the
   * subscription exactly once (idempotency gate event + row lock) and a failure on a renewal starts dunning.
   * The synthetic success carries the stored amount, so it passes the amount check by construction.
   */
  async reconcile(paymentId: string, body: { resolution?: ReconcileResolution; reason: string }, actorId: string | null = null): Promise<ReconcileOutcome> {
    if (!isUuid(paymentId)) throw apiError(404, 'payment_not_found');
    const reason = mustHaveReason(body.reason);
    const p = await this.store.platform((trx) => this.store.findPayment(trx, paymentId, false));
    if (!p) throw apiError(404, 'payment_not_found');
    if (p.status !== 'pending') return { outcome: 'noop', paymentStatus: p.status };

    let source: 'gateway' | 'admin';
    let txn: ParsedTransactionWebhook | null = await this.gateway.queryPayment(p.id);
    if (txn) {
      source = 'gateway';
      // The tenant and payment come from our own row, never from the gateway's answer.
      txn = { ...txn, paymentId: p.id };
    } else if (body.resolution) {
      source = 'admin';
      txn = {
        kind: 'transaction', paymentId: p.id, providerTxnId: `admin:${p.id}`, providerOrderId: p.providerOrderId ?? `admin:${p.id}`,
        success: body.resolution === 'success', amountPiasters: toPiasters(p.amountEgp), currency: 'EGP', method: null, cardToken: null,
        raw: { admin: true, resolution: body.resolution },
      };
    } else {
      return { outcome: 'unknown', paymentStatus: p.status };
    }

    // The audit row is written inside the same transaction as the money change, and only when it applied: a
    // duplicate result (a concurrent winner already settled it) writes no audit row (the winner's call did).
    const resolution = source === 'admin' ? body.resolution : undefined;
    const r = await this.webhook.applyTransaction(txn, undefined, (trx) =>
      this.audit.record(trx, {
        tenantId: p.tenantId, actorType: 'admin', actorId, action: 'admin.payment_reconciled', entity: 'billing_payment', entityId: p.id,
        data: { reason, source, resolution, result: 'processed', paymentKind: p.kind },
      }),
    );
    const now = await this.store.platform((trx) => this.store.findPayment(trx, p.id, false));
    return { outcome: 'applied', paymentStatus: now?.status ?? p.status, source, webhook: r.status };
  }
}
