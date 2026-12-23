import type { PlanCode } from './plans';

export const PAYMENT_GATEWAY = Symbol('PAYMENT_GATEWAY');

/** The gateway reports the first three; `cash` and `bank_transfer` come only from a payment an admin recorded. */
export type PayMethod = 'card' | 'wallet' | 'instapay' | 'cash' | 'bank_transfer';

export interface ParsedCardToken {
  token: string;
  last4: string;
  brand: string;
  fingerprint: string;
}

export interface ParsedTransactionWebhook {
  kind: 'transaction';
  paymentId: string;
  providerTxnId: string;
  providerOrderId: string;
  success: boolean;
  /** Paymob `pending: true` (wallet, InstaPay, 3DS in progress): not a decision, must not fail the payment. */
  pending?: boolean;
  amountPiasters: bigint;
  currency: string;
  method: PayMethod | null;
  cardToken: ParsedCardToken | null;
  /** Scrubbed of PAN-like fields. */
  raw: object;
}

/** The separate saved-card callback; links to a payment via the provider order (or merchant order id when present). */
export interface ParsedTokenWebhook {
  kind: 'token';
  paymentId: string | null;
  providerOrderId: string;
  cardToken: ParsedCardToken;
  /** Scrubbed of PAN-like fields. */
  raw: object;
}

export type ParsedWebhook = ParsedTransactionWebhook | ParsedTokenWebhook;

/**
 * Outcome of a saved-token charge. `failed` only for an explicit decline (or a refusal before any money could move);
 * `unknown` when the pay request may have been accepted (timeout, network error, 5xx, unparseable answer): the payment
 * stays pending, the in-flight guard keeps blocking new charges and reconcile settles it.
 */
export type ChargeResult = { status: 'success' | 'failed' | 'unknown'; providerTxnId: string | null; error?: string };

export interface PaymentGateway {
  createIntention(i: {
    paymentId: string;
    tenantId: string;
    amountPiasters: bigint;
    currency: 'EGP';
    planCode: PlanCode;
    email: string;
    saveCard: boolean;
  }): Promise<{ checkoutUrl: string; providerOrderId: string }>;
  chargeToken(i: {
    paymentId: string;
    tenantId: string;
    amountPiasters: bigint;
    cardToken: string;
  }): Promise<ChargeResult>;
  verifyWebhook(rawBody: string, query: Record<string, string>, headers: Record<string, string>): boolean;
  parseWebhook(rawBody: string): ParsedWebhook;
  /** For reconcile: the provider's view of a payment, or null if unknown. */
  queryPayment(paymentId: string): Promise<ParsedTransactionWebhook | null>;
}
