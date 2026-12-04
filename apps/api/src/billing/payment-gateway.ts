import type { PlanCode } from './plans';

export const PAYMENT_GATEWAY = Symbol('PAYMENT_GATEWAY');

export type PayMethod = 'card' | 'wallet' | 'instapay';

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
  }): Promise<{ status: 'success' | 'failed'; providerTxnId: string | null; error?: string }>;
  verifyWebhook(rawBody: string, query: Record<string, string>, headers: Record<string, string>): boolean;
  parseWebhook(rawBody: string): ParsedWebhook;
  /** For reconcile: the provider's view of a payment, or null if unknown. */
  queryPayment(paymentId: string): Promise<ParsedTransactionWebhook | null>;
}
