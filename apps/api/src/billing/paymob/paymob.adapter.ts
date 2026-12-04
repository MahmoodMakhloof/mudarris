import { createHash, createHmac, timingSafeEqual } from 'node:crypto';
import type { ChargeResult, ParsedCardToken, ParsedTransactionWebhook, ParsedWebhook, PayMethod, PaymentGateway } from '../payment-gateway';

const BASE = 'https://accept.paymob.com';
/** Per-request timeout for the token charge; a timeout after the pay request is sent is an `unknown` outcome. */
const CHARGE_TIMEOUT_MS = 20_000;

/**
 * Paymob transaction-processed callback: the HMAC is SHA-512 over these fields' values
 * concatenated in exactly this order (dotted keys are paths into `obj`).
 * OWNER-VERIFY: confirm against the Paymob sandbox (spec §5.4 / §15).
 */
export const HMAC_FIELDS: readonly string[] = [
  'amount_cents',
  'created_at',
  'currency',
  'error_occured',
  'has_parent_transaction',
  'id',
  'integration_id',
  'is_3d_secure',
  'is_auth',
  'is_capture',
  'is_refunded',
  'is_standalone_payment',
  'is_voided',
  'order.id',
  'owner',
  'pending',
  'source_data.pan',
  'source_data.sub_type',
  'source_data.type',
  'success',
];

/**
 * Saved-card callback (type 'TOKEN') signs a different field set, same rules.
 * OWNER-VERIFY: sandbox-unverified, ported from the previous working implementation.
 */
export const CARD_TOKEN_HMAC_FIELDS: readonly string[] = [
  'card_subtype',
  'created_at',
  'email',
  'id',
  'masked_pan',
  'merchant_id',
  'order_id',
  'token',
];

export interface PaymobConfig {
  apiKey: string;
  secretKey: string;
  publicKey: string;
  hmacSecret: string;
  integrationIds: { card: number; wallet: number; instapay: number };
}

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Json = Record<string, any>;
type FetchFn = typeof fetch;

/** Exact key names only (case-insensitive); substrings such as `company` must survive. */
const SCRUB_RE = /^(pan|card_number|cvv|cvc|masked_pan|token|card_token|saved_card_token)$/i;

function isTokenCallback(body: Json): boolean {
  return body?.type === 'TOKEN' || (!!body?.obj?.token && !!body?.obj?.masked_pan);
}

export function scrub(v: unknown): unknown {
  if (Array.isArray(v)) return v.map(scrub);
  if (v && typeof v === 'object') {
    const out: Json = {};
    for (const [k, x] of Object.entries(v as Json)) if (!SCRUB_RE.test(k)) out[k] = scrub(x);
    return out;
  }
  return v;
}

function pick(obj: Json, path: string): string {
  const v = path.split('.').reduce<unknown>((a, p) => (a == null ? a : (a as Json)[p]), obj);
  return v === undefined || v === null ? '' : String(v);
}

function methodOf(subType: unknown): PayMethod | null {
  if (typeof subType !== 'string') return null;
  const s = subType.toLowerCase();
  if (s.includes('wallet')) return 'wallet';
  if (s.includes('instapay') || s.includes('bank') || s.includes('nbe')) return 'instapay';
  if (s.includes('card') || s === 'token' || s === 'masterpass') return 'card';
  return null;
}

export class PaymobAdapter implements PaymentGateway {
  constructor(
    private readonly cfg: PaymobConfig,
    private readonly fetchFn: FetchFn = fetch,
  ) {}

  async createIntention(i: Parameters<PaymentGateway['createIntention']>[0]) {
    const ids = this.cfg.integrationIds;
    const amount = Number(i.amountPiasters);
    const res = await this.fetchFn(`${BASE}/v1/intention/`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Token ${this.cfg.secretKey}` },
      body: JSON.stringify({
        amount,
        currency: i.currency,
        payment_methods: [ids.card, ids.wallet, ids.instapay],
        items: [{ name: `Mudarris ${i.planCode}`, amount, quantity: 1 }],
        billing_data: { email: i.email, first_name: 'Mudarris', last_name: 'Teacher', phone_number: 'NA', country: 'EG' },
        customer: { email: i.email },
        merchant_order_id: i.paymentId,
        special_reference: i.paymentId,
        extras: { tenant_id: i.tenantId, payment_id: i.paymentId, plan_code: i.planCode, save_card: i.saveCard },
      }),
    });
    if (!res.ok) throw new Error(`Paymob intention failed: ${res.status}`);
    const data = (await res.json()) as { client_secret: string; id?: string | number };
    return {
      checkoutUrl: `${BASE}/unifiedcheckout/?publicKey=${this.cfg.publicKey}&clientSecret=${data.client_secret}`,
      providerOrderId: data.id != null ? String(data.id) : '',
    };
  }

  private async authToken(): Promise<string> {
    const res = await this.fetchFn(`${BASE}/api/auth/tokens`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ api_key: this.cfg.apiKey }),
    });
    if (!res.ok) throw new Error(`Paymob auth failed: ${res.status}`);
    return ((await res.json()) as { token: string }).token;
  }

  // OWNER-VERIFY: the saved-token (MIT) charge flow is unverified against the sandbox.
  async chargeToken(i: Parameters<PaymentGateway['chargeToken']>[0]): Promise<ChargeResult> {
    const amount = Number(i.amountPiasters);
    const post = (path: string, body: object) =>
      this.fetchFn(`${BASE}${path}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
        signal: AbortSignal.timeout(CHARGE_TIMEOUT_MS),
      });
    // Until the pay request is sent no money can move, so a failure before it is a definite `failed`.
    let paySent = false;
    try {
      const auth_token = await this.authToken();
      const orderRes = await post('/api/ecommerce/orders', {
        auth_token,
        delivery_needed: false,
        amount_cents: amount,
        currency: 'EGP',
        merchant_order_id: i.paymentId,
        items: [],
      });
      if (!orderRes.ok) return { status: 'failed', providerTxnId: null, error: `order ${orderRes.status}` };
      const order = (await orderRes.json()) as { id: number };
      const keyRes = await post('/api/acceptance/payment_keys', {
        auth_token,
        amount_cents: amount,
        currency: 'EGP',
        order_id: order.id,
        integration_id: this.cfg.integrationIds.card,
        billing_data: {
          email: 'billing@mudarris.online', first_name: 'Mudarris', last_name: 'Teacher', phone_number: 'NA',
          country: 'EG', city: 'NA', street: 'NA', building: 'NA', floor: 'NA', apartment: 'NA',
        },
      });
      if (!keyRes.ok) return { status: 'failed', providerTxnId: null, error: `payment_key ${keyRes.status}` };
      const paymentKey = ((await keyRes.json()) as { token: string }).token;
      paySent = true;
      const payRes = await post('/api/acceptance/payments/pay', {
        source: { identifier: i.cardToken, subtype: 'TOKEN' },
        payment_token: paymentKey,
      });
      // 5xx: Paymob may have processed it; 4xx: the request was refused outright.
      if (payRes.status >= 500) return { status: 'unknown', providerTxnId: null, error: `pay ${payRes.status}` };
      let pay: { success?: boolean | string; pending?: boolean | string; id?: number; data?: { message?: string } };
      try {
        pay = (await payRes.json()) as typeof pay;
      } catch {
        return { status: 'unknown', providerTxnId: null, error: 'pay response unparseable' };
      }
      if (pay === null || typeof pay !== 'object') return { status: 'unknown', providerTxnId: null, error: 'pay response unparseable' };
      const txn = pay.id != null ? String(pay.id) : null;
      if (pay.success === true || pay.success === 'true') {
        return pay.pending === true || pay.pending === 'true' ? { status: 'unknown', providerTxnId: txn, error: 'pending' } : { status: 'success', providerTxnId: txn };
      }
      if (pay.success === false || pay.success === 'false') {
        if (pay.pending === true || pay.pending === 'true') return { status: 'unknown', providerTxnId: txn, error: 'pending' };
        return { status: 'failed', providerTxnId: txn, error: pay.data?.message ?? 'charge declined' };
      }
      if (!payRes.ok) return { status: 'failed', providerTxnId: txn, error: `pay ${payRes.status}` };
      return { status: 'unknown', providerTxnId: txn, error: 'pay response without a verdict' };
    } catch (e) {
      const error = e instanceof Error ? e.message : 'charge error';
      return paySent ? { status: 'unknown', providerTxnId: null, error } : { status: 'failed', providerTxnId: null, error };
    }
  }

  verifyWebhook(rawBody: string, query: Record<string, string>): boolean {
    let body: Json;
    try {
      body = JSON.parse(rawBody) as Json;
    } catch {
      return false;
    }
    const hmac = query?.hmac || (typeof body?.hmac === 'string' ? body.hmac : '');
    if (!hmac || !body?.obj || typeof body.obj !== 'object') return false;
    const expected = createHmac('sha512', this.cfg.hmacSecret)
      .update((isTokenCallback(body) ? CARD_TOKEN_HMAC_FIELDS : HMAC_FIELDS).map((f) => pick(body.obj, f)).join(''))
      .digest('hex');
    const a = Buffer.from(expected);
    const b = Buffer.from(hmac.toLowerCase());
    return a.length === b.length && timingSafeEqual(a, b);
  }

  parseWebhook(rawBody: string): ParsedWebhook {
    const body = JSON.parse(rawBody) as Json;
    if (isTokenCallback(body)) return this.parseTokenObj(body.obj ?? {});
    return this.parseObj(body.obj ?? {});
  }

  private cardOf(token: string, pan: string, brand: string): ParsedCardToken {
    return {
      token,
      last4: pan.slice(-4),
      brand,
      // Masked PAN is all Paymob exposes; hash it with brand as the best available card fingerprint.
      fingerprint: createHash('sha256').update(`${pan}|${brand}`).digest('hex'),
    };
  }

  private parseTokenObj(obj: Json): ParsedWebhook {
    if (typeof obj.token !== 'string' || !obj.token) throw new Error('Invalid Paymob token callback: missing token');
    const merchant = obj.merchant_order_id ?? obj.order?.merchant_order_id;
    return {
      kind: 'token',
      paymentId: merchant ? String(merchant) : null,
      providerOrderId: String(obj.order_id ?? ''),
      cardToken: this.cardOf(obj.token, String(obj.masked_pan ?? ''), String(obj.card_subtype ?? '')),
      raw: scrub(obj) as object,
    };
  }

  private parseObj(obj: Json): ParsedTransactionWebhook {
    const cents = Number(obj.amount_cents);
    if (obj.amount_cents === undefined || obj.amount_cents === null || obj.amount_cents === '' || !Number.isFinite(cents)) {
      throw new Error('Invalid Paymob payload: amount_cents is missing or not numeric');
    }
    const pan = typeof obj.source_data?.pan === 'string' ? obj.source_data.pan : '';
    const token: unknown = obj.source_data?.token ?? obj.card_token;
    const method = methodOf(obj.source_data?.sub_type);
    const brand = String(obj.source_data?.type ?? '');
    const paymentId = String(obj.order?.merchant_order_id ?? obj.merchant_order_id ?? '');
    return {
      kind: 'transaction',
      paymentId,
      providerTxnId: String(obj.id ?? ''),
      providerOrderId: String(obj.order?.id ?? ''),
      success: obj.success === true || obj.success === 'true' ? !(obj.error_occured === true || obj.error_occured === 'true') : false,
      pending: obj.pending === true || obj.pending === 'true',
      amountPiasters: BigInt(Math.trunc(cents)),
      currency: String(obj.currency ?? 'EGP'),
      method,
      cardToken:
        method === 'card' && typeof token === 'string' && token
          ? this.cardOf(token, pan, brand)
          : null,
      raw: scrub(obj) as object,
    };
  }

  // OWNER-VERIFY: transaction inquiry by merchant_order_id (reconcile), sandbox-unverified.
  async queryPayment(paymentId: string): Promise<ParsedTransactionWebhook | null> {
    const auth_token = await this.authToken();
    const res = await this.fetchFn(`${BASE}/api/ecommerce/orders/transaction_inquiry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ auth_token, merchant_order_id: paymentId }),
    });
    if (res.status === 404) return null;
    if (!res.ok) throw new Error(`Paymob inquiry failed: ${res.status}`);
    const obj = (await res.json()) as Json;
    if (!obj || obj.id == null) return null;
    const parsed = this.parseObj(obj);
    if (!parsed.paymentId) parsed.paymentId = paymentId;
    return parsed;
  }
}
