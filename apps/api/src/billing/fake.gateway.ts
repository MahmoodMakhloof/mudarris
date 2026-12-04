import { createHmac, timingSafeEqual } from 'node:crypto';
import { scrub } from './paymob/paymob.adapter';
import type { ParsedTransactionWebhook, ParsedWebhook, PaymentGateway } from './payment-gateway';

export const FAKE_WEBHOOK_SECRET = 'fake-gateway-test-secret';

type Body = {
  kind?: 'transaction';
  paymentId: string;
  txnId: string;
  orderId: string;
  success: boolean;
  amountPiasters: string;
  currency: string;
  token?: string;
  last4?: string;
  brand?: string;
  hmac?: string;
};

type TokenBody = { kind: 'token'; paymentId: string | null; orderId: string; token: string; last4: string; brand: string; hmac?: string };

const signToken = (b: TokenBody) =>
  createHmac('sha512', FAKE_WEBHOOK_SECRET)
    .update(['token', b.paymentId ?? '', b.orderId, b.token, b.last4, b.brand].join('|'))
    .digest('hex');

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
  readonly known = new Map<string, ParsedTransactionWebhook>();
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

  verifyWebhook(rawBody: string): boolean {
    try {
      const b = JSON.parse(rawBody) as Body | TokenBody;
      if (typeof b.hmac !== 'string') return false;
      const a = Buffer.from(b.kind === 'token' ? signToken(b) : sign(b));
      const c = Buffer.from(b.hmac);
      return a.length === c.length && timingSafeEqual(a, c);
    } catch {
      return false;
    }
  }

  parseWebhook(rawBody: string): ParsedWebhook {
    const j = JSON.parse(rawBody) as Body | TokenBody;
    if (j.kind === 'token') {
      return {
        kind: 'token',
        paymentId: j.paymentId,
        providerOrderId: j.orderId,
        cardToken: { token: j.token, last4: j.last4, brand: j.brand, fingerprint: `fake-fp-${j.last4}-${j.brand}` },
        raw: scrub({ type: 'TOKEN', obj: { order_id: j.orderId, token: j.token, masked_pan: `xxxx-xxxx-xxxx-${j.last4}`, card_subtype: j.brand } }) as object,
      };
    }
    const b = j;
    return {
      kind: 'transaction',
      paymentId: b.paymentId,
      providerTxnId: b.txnId,
      providerOrderId: b.orderId,
      success: b.success,
      amountPiasters: BigInt(b.amountPiasters),
      currency: b.currency,
      method: 'card',
      cardToken: b.token ? { token: b.token, last4: b.last4 ?? '4242', brand: b.brand ?? 'visa', fingerprint: `fake-fp-${b.last4 ?? '4242'}-${b.brand ?? 'visa'}` } : null,
      raw: scrub({
        type: 'TRANSACTION',
        obj: { id: b.txnId, success: b.success, order: { id: b.orderId, merchant_order_id: b.paymentId }, source_data: { type: 'card', sub_type: 'MasterCard', pan: '2346', token: b.token } },
      }) as object,
    };
  }

  async queryPayment(paymentId: string) {
    this.calls.push({ method: 'queryPayment', args: paymentId });
    return this.known.get(paymentId) ?? null;
  }

  /** A signed saved-card (token) callback body. */
  tokenWebhookFor(paymentId: string | null, o: { token?: string; last4?: string; brand?: string; orderId?: string } = {}): string {
    const b: TokenBody = {
      kind: 'token',
      paymentId,
      orderId: o.orderId ?? (paymentId ? `fake-order-${paymentId}` : 'fake-order'),
      token: o.token ?? 'fake-card-token',
      last4: o.last4 ?? '4242',
      brand: o.brand ?? 'visa',
    };
    b.hmac = signToken(b);
    return JSON.stringify(b);
  }

  /** A signed webhook body for `paymentId`; amount defaults to the intention's amount (or 0). */
  webhookFor(paymentId: string, o: { success: boolean; amount?: bigint; txnId?: string; token?: string; last4?: string; brand?: string }): string {
    const b: Body = {
      paymentId,
      txnId: o.txnId ?? `fake-txn-${paymentId}`,
      orderId: `fake-order-${paymentId}`,
      success: o.success,
      amountPiasters: String(o.amount ?? this.amounts.get(paymentId) ?? 0n),
      currency: 'EGP',
      ...(o.token ? { token: o.token, last4: o.last4, brand: o.brand } : {}),
    };
    b.hmac = sign(b);
    return JSON.stringify(b);
  }
}
