import type { PlanCode } from './plans';

export const PAYMENT_GATEWAY = Symbol('PAYMENT_GATEWAY');

export type PayMethod = 'card' | 'wallet' | 'instapay';

export interface ParsedWebhook {
  paymentId: string;
  providerTxnId: string;
  providerOrderId: string;
  success: boolean;
  amountPiasters: bigint;
  currency: string;
  method: PayMethod | null;
  cardToken: { token: string; last4: string; brand: string; fingerprint: string } | null;
  /** Scrubbed of PAN-like fields. */
  raw: object;
}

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
  queryPayment(paymentId: string): Promise<ParsedWebhook | null>;
}
