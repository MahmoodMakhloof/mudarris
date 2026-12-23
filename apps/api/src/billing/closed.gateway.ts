import type { ChargeResult, ParsedTransactionWebhook, ParsedWebhook, PaymentGateway } from './payment-gateway';

/** Thrown by the closed gateway wherever a payment would start. */
export class PaymentsClosedError extends Error {
  constructor() {
    super('payments are closed (BILLING_GATEWAY=off)');
  }
}

/**
 * BILLING_GATEWAY=off: no payment can be taken. This is how the API runs in production before the Paymob
 * account exists (the fake gateway is refused there: its signing secret is public). Nothing here can mark
 * anything as paid: an intention throws, a saved-card charge is refused before any money could move, no
 * webhook ever verifies, and a payment query knows nothing.
 */
export class ClosedGateway implements PaymentGateway {
  createIntention(): Promise<never> {
    return Promise.reject(new PaymentsClosedError());
  }

  chargeToken(): Promise<ChargeResult> {
    return Promise.resolve({ status: 'failed', providerTxnId: null, error: 'payments_closed' });
  }

  verifyWebhook(): boolean {
    return false;
  }

  parseWebhook(): ParsedWebhook {
    throw new PaymentsClosedError();
  }

  queryPayment(): Promise<ParsedTransactionWebhook | null> {
    return Promise.resolve(null);
  }
}

export const paymentsClosed = (gateway: PaymentGateway): boolean => gateway instanceof ClosedGateway;
