/* eslint-disable @typescript-eslint/no-explicit-any, @typescript-eslint/no-unused-vars */
import { createHmac, timingSafeEqual } from 'node:crypto';
import type { ParsedWebhook, PaymentGateway } from './payment-gateway';

export const FAKE_WEBHOOK_SECRET = 'fake-gateway-test-secret';

type Body = {
  paymentId: string;
  txnId: string;
  orderId: string;
  success: boolean;
  amountPiasters: string;
  currency: string;
  hmac?: string;
};

const sign = (b: Body) =>
  createHmac('sha512', FAKE_WEBHOOK_SECRET)
    .update([b.paymentId, b.txnId, b.orderId, b.success, b.amountPiasters, b.currency].join('|'))
    .digest('hex');

/** In-memory gateway for tests and local dev (BILLING_GATEWAY=fake). */
export class FakeGateway implements PaymentGateway {
  readonly calls: { method: string; args: unknown }[] = [];
  nextChargeResult: { status: 'success' | 'failed'; providerTxnId: string | null; error?: string } = {
    status: 'success',
    providerTxnId: 'fake-txn-charge',
  };
  /** Set by tests for queryPayment; keyed by paymentId. */
  readonly known = new Map<string, ParsedWebhook>();
  private amounts = new Map<string, bigint>();

  async createIntention(i: Parameters<PaymentGateway['createIntention']>[0]) {
    this.calls.push({ method: 'createIntention', args: i });
    this.amounts.set(i.paymentId, i.amountPiasters);
    return { checkoutUrl: `https://fake-gateway.test/checkout/${i.paymentId}`, providerOrderId: `fake-order-${i.paymentId}` };
  }

  async chargeToken(i: Parameters<PaymentGateway['chargeToken']>[0]) {
    this.calls.push({ method: 'chargeToken', args: i });
    return this.nextChargeResult;
  }

  verifyWebhook(rawBody: string, _query: Record<string, string>, _headers: Record<string, string>): boolean {
    try {
      const b = JSON.parse(rawBody) as Body;
      if (typeof b.hmac !== 'string') return false;
      const a = Buffer.from(sign(b));
      const c = Buffer.from(b.hmac);
      return a.length === c.length && timingSafeEqual(a, c);
    } catch {
      return false;
    }
  }

  parseWebhook(rawBody: string): ParsedWebhook {
    const b = JSON.parse(rawBody) as Body;
    return {
      paymentId: b.paymentId,
      providerTxnId: b.txnId,
      providerOrderId: b.orderId,
      success: b.success,
      amountPiasters: BigInt(b.amountPiasters),
      currency: b.currency,
      method: 'card',
      cardToken: null,
      raw: { paymentId: b.paymentId, txnId: b.txnId, success: b.success },
    };
  }

  async queryPayment(paymentId: string) {
    this.calls.push({ method: 'queryPayment', args: paymentId });
    return this.known.get(paymentId) ?? null;
  }

  /** A signed webhook body for `paymentId`; amount defaults to the intention's amount (or 0). */
  webhookFor(paymentId: string, o: { success: boolean; amount?: bigint; txnId?: string }): string {
    const b: Body = {
      paymentId,
      txnId: o.txnId ?? `fake-txn-${paymentId}`,
      orderId: `fake-order-${paymentId}`,
      success: o.success,
      amountPiasters: String(o.amount ?? this.amounts.get(paymentId) ?? 0n),
      currency: 'EGP',
    };
    b.hmac = sign(b);
    return JSON.stringify(b);
  }
}
