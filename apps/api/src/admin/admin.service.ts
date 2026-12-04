import { Inject, Injectable } from '@nestjs/common';
import { AuditService } from '../audit/audit.service';
import { apiError } from '../common/api-error';
import { isUuid } from '../common/uuid';
import { BILLING_STORE, type BillingStore } from '../billing/billing.store';
import { PAYMENT_GATEWAY, type ParsedTransactionWebhook, type PaymentGateway } from '../billing/payment-gateway';
import { toPiasters } from '../billing/piasters';
import { ReferralService } from '../billing/referral.service';
import { SubscriptionService } from '../billing/subscription.service';
import { WebhookService } from '../billing/webhook.service';

export type ReconcileResolution = 'failed' | 'success';

export interface ReconcileOutcome {
  /** noop: payment was not pending. applied: settled (by the gateway's answer or the explicit resolution). unknown: gateway has no record and no resolution was given. */
  outcome: 'noop' | 'applied' | 'unknown';
  paymentStatus: string;
  source?: 'gateway' | 'admin';
  webhook?: 'processed' | 'duplicate' | 'rejected';
}

function mustHaveReason(reason: unknown): string {
  if (typeof reason !== 'string' || reason.trim() === '') throw apiError(400, 'validation_failed', 'reason: required');
  if (reason.trim().length > 500) throw apiError(400, 'validation_failed', 'reason: at most 500 characters');
  return reason.trim();
}

function mustBeTenantId(id: string): string {
  if (!isUuid(id)) throw apiError(404, 'tenant_not_found');
  return id;
}

/**
 * Admin mutations. Every one writes an `admin.*` audit row in the same transaction as the change (actor type
 * `admin`, no actor id: the shared bearer identifies no person) carrying the reason. Tenant-scoped work runs in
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
  ) {}

  async suspend(tenantId: string, reason: string) {
    reason = mustHaveReason(reason);
    mustBeTenantId(tenantId);
    return this.store.forTenant(tenantId, async (trx) => {
      const before = await this.subs.getForTenant(trx, tenantId);
      const after = await this.subs.suspend(trx, tenantId, 'admin');
      if (after.status !== before.status) {
        await this.audit.record(trx, { tenantId, actorType: 'admin', actorId: null, action: 'admin.tenant_suspended', entity: 'tenant', entityId: tenantId, data: { reason, from: before.status } });
      }
      return { status: after.status };
    });
  }

  async restore(tenantId: string, reason: string) {
    reason = mustHaveReason(reason);
    mustBeTenantId(tenantId);
    return this.store.forTenant(tenantId, async (trx) => {
      const before = await this.subs.getForTenant(trx, tenantId);
      const after = await this.subs.restore(trx, tenantId);
      if (after.status !== before.status) {
        await this.audit.record(trx, { tenantId, actorType: 'admin', actorId: null, action: 'admin.tenant_restored', entity: 'tenant', entityId: tenantId, data: { reason, to: after.status } });
      }
      return { status: after.status };
    });
  }

  /** Rule: see SubscriptionService.extendTrial (trial, or suspended-after-expiry back to trial; anything else 409). `days` is 1..90. */
  async extendTrial(tenantId: string, days: number, reason: string) {
    mustBeTenantId(tenantId);
    reason = mustHaveReason(reason);
    if (!Number.isInteger(days) || days < 1 || days > 90) throw apiError(400, 'validation_failed', 'days: must be an integer from 1 to 90');
    return this.store.forTenant(tenantId, async (trx) => {
      const before = await this.subs.getForTenant(trx, tenantId);
      const after = await this.subs.extendTrial(trx, tenantId, days);
      await this.audit.record(trx, {
        tenantId, actorType: 'admin', actorId: null, action: 'admin.trial_extended', entity: 'tenant', entityId: tenantId,
        data: { reason, days, from: before.status, trialEndsAt: after.trialEndsAt!.toISOString() },
      });
      return { status: after.status, trialEndsAt: after.trialEndsAt!.toISOString() };
    });
  }

  /** Free months: extends an active period, otherwise banks them for the next activation (SubscriptionService.applyCredit). Reason is mandatory. */
  async grantMonths(tenantId: string, months: number, reason: string) {
    mustBeTenantId(tenantId);
    reason = mustHaveReason(reason);
    if (!Number.isInteger(months) || months < 1 || months > 24) throw apiError(400, 'validation_failed', 'months: must be an integer from 1 to 24');
    return this.store.forTenant(tenantId, async (trx) => {
      const after = await this.subs.applyCredit(trx, tenantId, months);
      await this.audit.record(trx, { tenantId, actorType: 'admin', actorId: null, action: 'admin.months_granted', entity: 'tenant', entityId: tenantId, data: { reason, months } });
      return { status: after.status, creditMonths: after.creditMonths, currentPeriodEnd: after.currentPeriodEnd ? after.currentPeriodEnd.toISOString() : null };
    });
  }

  /** held_fraud only; one resolution per reward (409 afterwards). Reason is mandatory. */
  async resolveReferral(rewardId: string, decision: 'grant' | 'reject', reason: string) {
    reason = mustHaveReason(reason);
    if (!isUuid(rewardId)) throw apiError(404, 'reward_not_found');
    const out = await this.referral.resolveHeld(rewardId, decision, (trx, r) =>
      this.audit.record(trx, {
        tenantId: null, actorType: 'admin', actorId: null, action: 'admin.referral_resolved', entity: 'referral_reward', entityId: r.id,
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
  async reconcile(paymentId: string, body: { resolution?: ReconcileResolution; reason: string }): Promise<ReconcileOutcome> {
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
        tenantId: p.tenantId, actorType: 'admin', actorId: null, action: 'admin.payment_reconciled', entity: 'billing_payment', entityId: p.id,
        data: { reason, source, resolution, result: 'processed', paymentKind: p.kind },
      }),
    );
    const now = await this.store.platform((trx) => this.store.findPayment(trx, p.id, false));
    return { outcome: 'applied', paymentStatus: now?.status ?? p.status, source, webhook: r.status };
  }
}
