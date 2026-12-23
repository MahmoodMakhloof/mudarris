import { createHash } from 'node:crypto';
import { Inject, Injectable, Logger } from '@nestjs/common';
import { apiError } from '../common/api-error';
import { AuditService } from '../audit/audit.service';
import { isUuid } from '../common/uuid';
import { BILLING_STORE, type BillingStore, type PaymentRow } from './billing.store';
import { BILLING_ENC_KEY_TOKEN, SUBSCRIPTION_SERVICE_NOW } from './billing.tokens';
import { encryptToken } from './card-crypto';
import { PAYMENT_GATEWAY, type ParsedCardToken, type ParsedTokenWebhook, type ParsedTransactionWebhook, type PaymentGateway } from './payment-gateway';
import { PaymentSucceededHooks, type PaymentSucceededEvent } from './payment-hooks';
import { toPiasters } from './piasters';
import { SubscriptionService, type Trx } from './subscription.service';

export type WebhookResult = {
  status: 'processed' | 'duplicate' | 'rejected';
  /** Why a payload was rejected; `bad_signature` is the only one the controller answers with 401. */
  reason?: 'bad_signature' | 'bad_payload' | 'unknown_order';
};

const sha = (s: string) => createHash('sha256').update(s).digest('hex').slice(0, 32);

/**
 * Verified Paymob callbacks. The tenant comes only from our own billing_payments row, never from the
 * request. Idempotent: the provider event id of every callback is claimed with INSERT ... ON CONFLICT DO
 * NOTHING inside the same transaction as the activation, so a replay changes nothing.
 */
@Injectable()
export class WebhookService {
  private readonly log = new Logger('BillingWebhook');

  constructor(
    @Inject(PAYMENT_GATEWAY) private readonly gateway: PaymentGateway,
    @Inject(BILLING_STORE) private readonly store: BillingStore,
    private readonly subs: SubscriptionService,
    private readonly audit: AuditService,
    private readonly hooks: PaymentSucceededHooks,
    @Inject(BILLING_ENC_KEY_TOKEN) private readonly encKey: Buffer | null,
    @Inject(SUBSCRIPTION_SERVICE_NOW) private readonly now: () => Date,
  ) {}

  async handle(rawBody: string, query: Record<string, string>, headers: Record<string, string>): Promise<WebhookResult> {
    let ok: boolean;
    try {
      ok = this.gateway.verifyWebhook(rawBody, query, headers);
    } catch {
      ok = false;
    }
    if (!ok) {
      await this.store.platform((trx) =>
        this.audit.record(trx, { tenantId: null, actorType: 'system', actorId: null, action: 'billing.webhook_rejected', entity: 'billing_webhook', data: { reason: 'bad_signature' } }),
      );
      return { status: 'rejected', reason: 'bad_signature' };
    }
    let parsed;
    try {
      parsed = this.gateway.parseWebhook(rawBody);
    } catch {
      this.log.warn('verified webhook with unparsable payload');
      return { status: 'rejected', reason: 'bad_payload' };
    }
    if (parsed.kind === 'token') return (await this.onToken(parsed)).result;
    return this.applyTransaction(parsed);
  }

  /**
   * The success/failure application path, shared with the billing job (token charges and reconcile):
   * idempotent per provider txn id, amount-checked, hooks run after commit. `at` overrides the clock.
   */
  async applyTransaction(w: ParsedTransactionWebhook, at?: Date, record?: (trx: Trx) => Promise<void>): Promise<WebhookResult> {
    const out = await this.onTransaction(w, at ?? this.now(), record);
    if (out.succeeded) await this.hooks.run(out.succeeded);
    return out.result;
  }

  // ---------------------------------------------------------------- transaction callbacks

  private async onTransaction(w: ParsedTransactionWebhook, at: Date, record?: (trx: Trx) => Promise<void>): Promise<{ result: WebhookResult; succeeded?: PaymentSucceededEvent }> {
    // `pending=true` (wallet, InstaPay, 3DS in progress, or an inquiry of a still-pending txn) is not a decision: change
    // nothing and claim no idempotency id, so the final callback for the same txn still applies.
    if (w.pending && !w.success) return { result: { status: 'duplicate' } };
    const known = isUuid(w.paymentId) ? await this.store.platform((trx) => this.store.findPayment(trx, w.paymentId, false)) : null;
    if (!known) {
      await this.store.platform((trx) =>
        this.store.insertEvent(trx, { tenantId: null, type: 'webhook_unknown_order', payload: { merchantOrderId: String(w.paymentId).slice(0, 64), txnId: w.providerTxnId, orderId: w.providerOrderId } }),
      );
      this.log.warn('webhook for unknown merchant order');
      return { result: { status: 'rejected', reason: 'unknown_order' } };
    }
    const tenantId = known.tenantId;

    return await this.store.forTenant(tenantId, async (trx) => {
      const out = await this.settle(trx, w, at, known, tenantId);
      // `record` (admin audit) commits or rolls back with the money change, and only when something was applied.
      if (record && out.result.status === 'processed') await record(trx);
      return out;
    });
  }

  private async settle(trx: Trx, w: ParsedTransactionWebhook, at: Date, known: PaymentRow, tenantId: string): Promise<{ result: WebhookResult; succeeded?: PaymentSucceededEvent }> {
    {
      const p = (await this.store.findPayment(trx, known.id, true))!;
      const gate = await this.store.insertEvent(trx, {
        tenantId,
        type: 'webhook_received',
        providerEventId: `paymob:txn:${w.providerTxnId}:${w.success ? 's' : 'f'}`,
        payload: { paymentId: p.id, txnId: w.providerTxnId, orderId: w.providerOrderId, success: w.success, amountPiasters: String(w.amountPiasters), raw: w.raw },
      });
      if (!gate) return { result: { status: 'duplicate' } };
      // A late or replayed callback after the order is settled changes nothing (no downgrade, no re-extension).
      if (p.status === 'success' || p.status === 'refunded') return { result: { status: 'duplicate' } };

      if (!w.success) {
        await this.store.updatePayment(trx, p.id, { status: 'failed', providerTxnId: w.providerTxnId, providerOrderId: w.providerOrderId, error: 'declined', raw: w.raw });
        if (p.kind === 'renewal') await this.subs.markRenewalFailed(trx, tenantId, at);
        return { result: { status: 'processed' } };
      }

      const expected = toPiasters(p.amountEgp);
      if (w.amountPiasters !== expected || w.currency !== 'EGP') {
        await this.store.updatePayment(trx, p.id, { status: 'failed', providerTxnId: w.providerTxnId, providerOrderId: w.providerOrderId, error: 'amount_mismatch', raw: w.raw });
        await this.store.insertEvent(trx, {
          tenantId, type: 'admin_alert', payload: { reason: 'amount_mismatch', paymentId: p.id, expectedPiasters: String(expected), receivedPiasters: String(w.amountPiasters), currency: w.currency, txnId: w.providerTxnId },
        });
        return { result: { status: 'processed' } };
      }

      const paidAt = at;
      await this.store.updatePayment(trx, p.id, { status: 'success', method: w.method, providerTxnId: w.providerTxnId, providerOrderId: w.providerOrderId, error: null, raw: w.raw, paidAt });
      await this.subs.applyPayment(trx, tenantId, { planCode: p.planCode, interval: p.interval, amountEgp: p.amountEgp, paidAt, paymentMethod: w.method, kind: p.kind });

      if (w.cardToken) await this.storeCard(trx, p, w.cardToken);
      else await this.attachPendingCard(trx, p, w.providerOrderId);
      return { result: { status: 'processed' }, succeeded: { tenantId, paymentId: p.id, kind: p.kind, planCode: p.planCode, amountEgp: p.amountEgp } };
    }
  }

  // ---------------------------------------------------------------- saved-card (token) callbacks

  private async onToken(w: ParsedTokenWebhook): Promise<{ result: WebhookResult; succeeded?: PaymentSucceededEvent }> {
    if (!this.encKey) {
      // Nothing written and the idempotency id stays free: a retry after the key is configured still works.
      this.log.error('card token callback received but BILLING_ENC_KEY is not set; answering 500 so Paymob retries');
      throw apiError(500, 'billing_not_configured');
    }
    const gateId = `paymob:token:${w.providerOrderId}:${sha(w.cardToken.token)}`;
    const found = await this.store.platform(async (trx) => {
      if (w.paymentId && isUuid(w.paymentId)) {
        const byId = await this.store.findPayment(trx, w.paymentId, false);
        if (byId) return byId;
      }
      return this.store.findPaymentByOrder(trx, w.providerOrderId);
    });

    if (!found) {
      // The transaction callback has not landed yet: park the card (encrypted) until it does.
      await this.store.platform((trx) => this.park(trx, null, w, gateId));
      return { result: { status: 'processed' } };
    }

    return await this.store.forTenant(found.tenantId, async (trx) => {
      const p = (await this.store.findPayment(trx, found.id, true))!;
      if (p.status !== 'success') {
        await this.park(trx, p, w, gateId);
        return { result: { status: 'processed' } };
      }
      const gate = await this.store.insertEvent(trx, { tenantId: p.tenantId, type: 'card_token_received', providerEventId: gateId, payload: { paymentId: p.id, orderId: w.providerOrderId, last4: w.cardToken.last4 } });
      if (!gate) return { result: { status: 'duplicate' } };
      await this.storeCard(trx, p, w.cardToken);
      return { result: { status: 'processed' } };
    });
  }

  private async park(trx: Trx, p: PaymentRow | null, w: ParsedTokenWebhook, gateId: string): Promise<void> {
    if (!this.encKey) {
      this.log.error('card token received but BILLING_ENC_KEY is not set; card not stored');
      return;
    }
    await this.store.insertEvent(trx, {
      tenantId: p?.tenantId ?? null,
      type: 'card_token_pending',
      providerEventId: gateId,
      payload: {
        orderId: w.providerOrderId,
        paymentId: p?.id ?? (w.paymentId && isUuid(w.paymentId) ? w.paymentId : null),
        token: encryptToken(w.cardToken.token, this.encKey), // never plaintext in events
        last4: w.cardToken.last4,
        brand: w.cardToken.brand,
        fingerprint: w.cardToken.fingerprint,
        raw: w.raw,
      },
    });
  }

  private async attachPendingCard(trx: Trx, p: PaymentRow, providerOrderId: string): Promise<void> {
    const pending = await this.store.findPendingCard(trx, { providerOrderId, paymentId: p.id });
    if (!pending) return;
    // Already encrypted when parked: store the ciphertext as-is.
    await this.store.saveCard(trx, { tenantId: p.tenantId, subscriptionId: p.subscriptionId, token: pending.token, last4: pending.last4, brand: pending.brand, fingerprint: pending.fingerprint });
    await this.store.insertEvent(trx, { tenantId: p.tenantId, type: 'card_token_attached', payload: { pendingId: pending.eventId, paymentId: p.id } });
  }

  private async storeCard(trx: Trx, p: PaymentRow, c: ParsedCardToken): Promise<void> {
    if (!this.encKey) {
      this.log.error('card token received but BILLING_ENC_KEY is not set; card not stored');
      return;
    }
    await this.store.saveCard(trx, { tenantId: p.tenantId, subscriptionId: p.subscriptionId, token: encryptToken(c.token, this.encKey), last4: c.last4, brand: c.brand, fingerprint: c.fingerprint });
  }
}
