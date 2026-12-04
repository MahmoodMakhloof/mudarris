import { createHmac } from 'node:crypto';
import type { ParsedTransactionWebhook, ParsedTokenWebhook } from '../payment-gateway';
import { CARD_TOKEN_HMAC_FIELDS, HMAC_FIELDS, PaymobAdapter } from './paymob.adapter';

const cfg = {
  apiKey: 'api', secretKey: 'sk_SECRET_VALUE', publicKey: 'pk_pub', hmacSecret: 'hmac-secret',
  integrationIds: { card: 11, wallet: 22, instapay: 33 },
};
const obj = () => ({
  amount_cents: 19900, created_at: '2026-12-04T10:00:00.000000', currency: 'EGP', error_occured: false,
  has_parent_transaction: false, id: 777, integration_id: 11, is_3d_secure: true, is_auth: false,
  is_capture: false, is_refunded: false, is_standalone_payment: true, is_voided: false,
  order: { id: 555, merchant_order_id: 'pay-1' }, owner: 9, pending: false,
  source_data: { pan: '2346', sub_type: 'MasterCard', type: 'card', token: 'tok_abc' }, success: true,
});
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Json = Record<string, any>;
const dig = (o: Json, p: string) => String(p.split('.').reduce<Json | undefined>((a, k) => a?.[k], o));
const signWith = (fields: readonly string[], o: Json) => createHmac('sha512', cfg.hmacSecret).update(fields.map((f) => dig(o, f)).join('')).digest('hex');
const sign = (o: Json) => signWith(HMAC_FIELDS, o);
const tokObj = () => ({ id: 1, token: 'tok_cb', masked_pan: 'xxxx-xxxx-xxxx-1234', card_subtype: 'Visa', created_at: 'c', email: 'e@x.y', merchant_id: 5, order_id: 555 });
const tokBody = (o: Json = tokObj(), hmac = signWith(CARD_TOKEN_HMAC_FIELDS, o)) => JSON.stringify({ type: 'TOKEN', obj: o, hmac });
const tx = (s: string) => new PaymobAdapter(cfg).parseWebhook(s) as ParsedTransactionWebhook;
const body = (o = obj(), hmac: string | undefined = sign(o)) => JSON.stringify({ type: 'TRANSACTION', obj: o, ...(hmac ? { hmac } : {}) });

describe('PaymobAdapter', () => {
  const noFetch = (async () => { throw new Error('network'); }) as unknown as typeof fetch;
  const a = new PaymobAdapter(cfg, noFetch);

  it('verifyWebhook accepts a correct HMAC (body or query)', () => {
    expect(a.verifyWebhook(body(), {})).toBe(true);
    expect(a.verifyWebhook(body(obj(), ''), { hmac: sign(obj()) })).toBe(true);
  });
  it('rejects a one-byte change, a missing hmac and wrong-length hmac', () => {
    const o = obj();
    const good = sign(o);
    expect(a.verifyWebhook(body({ ...o, amount_cents: 19901 }, good), {})).toBe(false);
    expect(a.verifyWebhook(body(o, ''), {})).toBe(false);
    expect(a.verifyWebhook(body(o, 'abcd'), {})).toBe(false);
    expect(a.verifyWebhook('not json', {})).toBe(false);
  });

  it('createIntention posts piasters, ids, merchant_order_id, tenant extras; no secret leak', async () => {
    const logs: string[] = [];
    const spy = jest.spyOn(console, 'log').mockImplementation((...x) => void logs.push(x.join(' ')));
    const fetchFn = jest.fn(async (_u: unknown, init: { headers: Record<string, string> }) => {
      expect(init.headers.Authorization).toBe('Token sk_SECRET_VALUE');
      return new Response(JSON.stringify({ client_secret: 'cs_1', id: 42 }), { status: 201 });
    });
    const g = new PaymobAdapter(cfg, fetchFn as unknown as typeof fetch);
    const r = await g.createIntention({ paymentId: 'pay-1', tenantId: 'ten-1', amountPiasters: 19900n, currency: 'EGP', planCode: 'basic', email: 'a@b.c', saveCard: true });
    spy.mockRestore();
    expect(fetchFn.mock.calls[0][0]).toBe('https://accept.paymob.com/v1/intention/');
    const sent = JSON.parse((fetchFn.mock.calls[0][1] as unknown as { body: string }).body);
    expect(sent).toMatchObject({ amount: 19900, currency: 'EGP', payment_methods: [11, 22, 33], merchant_order_id: 'pay-1' });
    expect(sent.extras.tenant_id).toBe('ten-1');
    expect(r.checkoutUrl).toBe('https://accept.paymob.com/unifiedcheckout/?publicKey=pk_pub&clientSecret=cs_1');
    expect(r.providerOrderId).toBe('42');
    expect(logs.join('')).not.toContain('sk_SECRET_VALUE');
  });
  it('createIntention failure does not include the secret', async () => {
    const g = new PaymobAdapter(cfg, (async () => new Response('bad', { status: 401 })) as unknown as typeof fetch);
    await expect(g.createIntention({ paymentId: 'p', tenantId: 't', amountPiasters: 1n, currency: 'EGP', planCode: 'basic', email: 'e', saveCard: false })).rejects.toThrow(/401/);
  });

  it('parseWebhook maps fields, extracts the token, and scrubs PAN-like keys from raw', () => {
    const p = tx(body());
    expect(p).toMatchObject({ paymentId: 'pay-1', providerTxnId: '777', providerOrderId: '555', success: true, amountPiasters: 19900n, currency: 'EGP', method: 'card' });
    expect(p.cardToken).toMatchObject({ token: 'tok_abc', last4: '2346', brand: 'card' });
    expect(JSON.stringify(p.raw)).not.toMatch(/"pan"|2346|card_number|cvv/i);
    const o = { ...obj(), card_number: '4111', data: { cvv: '123', cvc: '9', company: 'ACME', masked_pan: 'x', PAN: 'y' } };
    const raw = JSON.stringify(tx(body(o)).raw);
    expect(raw).not.toMatch(/4111|cvv|cvc|masked_pan|"pan"|"PAN"/i);
    expect(raw).toContain('"company":"ACME"');
  });
  it('a failed or errored transaction is not success', () => {
    expect(tx(body({ ...obj(), success: false })).success).toBe(false);
    expect(tx(body({ ...obj(), error_occured: true })).success).toBe(false);
  });

  it('a non-numeric or missing amount_cents is an invalid payload, not a BigInt throw', () => {
    const rest: Json = { ...obj() };
    delete rest.amount_cents;
    expect(() => a.parseWebhook(body(rest as ReturnType<typeof obj>, 'x'))).toThrow(/amount_cents/);
    expect(() => a.parseWebhook(body({ ...obj(), amount_cents: 'abc' } as unknown as ReturnType<typeof obj>))).toThrow(/amount_cents/);
  });

  it('card-token callback: verifies with its own field set, tamper fails, parses to kind token', () => {
    expect(a.verifyWebhook(tokBody(), {})).toBe(true);
    expect(a.verifyWebhook(tokBody({ ...tokObj(), token: 'evil' }, signWith(CARD_TOKEN_HMAC_FIELDS, tokObj())), {})).toBe(false);
    // a transaction-set signature is not valid for a token callback
    expect(a.verifyWebhook(tokBody(tokObj(), sign(tokObj())), {})).toBe(false);
    const p = a.parseWebhook(tokBody()) as ParsedTokenWebhook;
    expect(p).toMatchObject({ kind: 'token', paymentId: null, providerOrderId: '555', cardToken: { token: 'tok_cb', last4: '1234', brand: 'Visa' } });
    expect(JSON.stringify(p.raw)).not.toMatch(/masked_pan|1234/);
  });

  describe('chargeToken (MIT, owner-verify)', () => {
    const run = (responses: Response[]) => {
      const calls: { url: string; body: Json }[] = [];
      const f = (async (url: string, init: { body: string }) => {
        calls.push({ url, body: JSON.parse(init.body) });
        return responses.shift() as Response;
      }) as unknown as typeof fetch;
      return { calls, g: new PaymobAdapter(cfg, f) };
    };
    const ok = (b: object) => new Response(JSON.stringify(b), { status: 200 });
    const input = { paymentId: 'pay-9', tenantId: 't', amountPiasters: 19900n, cardToken: 'tok_saved' };

    it('runs auth, order, payment_key, pay and maps success', async () => {
      const { calls, g } = run([ok({ token: 'auth' }), ok({ id: 88 }), ok({ token: 'pk' }), ok({ success: true, id: 4242 })]);
      expect(await g.chargeToken(input)).toEqual({ status: 'success', providerTxnId: '4242' });
      expect(calls.map((c) => c.url.replace('https://accept.paymob.com', ''))).toEqual([
        '/api/auth/tokens', '/api/ecommerce/orders', '/api/acceptance/payment_keys', '/api/acceptance/payments/pay',
      ]);
      expect(calls[1].body).toMatchObject({ auth_token: 'auth', amount_cents: 19900, merchant_order_id: 'pay-9' });
      expect(calls[2].body).toMatchObject({ order_id: 88, integration_id: 11, amount_cents: 19900 });
      expect(calls[3].body).toEqual({ source: { identifier: 'tok_saved', subtype: 'TOKEN' }, payment_token: 'pk' });
    });
    it('maps a decline and an HTTP failure to failed', async () => {
      const d = run([ok({ token: 'a' }), ok({ id: 1 }), ok({ token: 'p' }), ok({ success: false, id: 5, data: { message: 'Insufficient' } })]);
      expect(await d.g.chargeToken(input)).toEqual({ status: 'failed', providerTxnId: '5', error: 'Insufficient' });
      const h = run([ok({ token: 'a' }), new Response('x', { status: 500 })]);
      expect(await h.g.chargeToken(input)).toMatchObject({ status: 'failed', providerTxnId: null, error: 'order 500' });
      expect(await new PaymobAdapter(cfg, noFetch).chargeToken(input)).toMatchObject({ status: 'failed' });
    });
  });

  describe('chargeToken ambiguous outcomes are unknown, never a decline (final I4)', () => {
    const mk = (pay: () => Promise<Response>) => {
      const f = (async (url: string) => {
        if (url.endsWith('/tokens')) return new Response(JSON.stringify({ token: 'a' }));
        if (url.endsWith('/orders')) return new Response(JSON.stringify({ id: 1 }));
        if (url.endsWith('/payment_keys')) return new Response(JSON.stringify({ token: 'p' }));
        return pay();
      }) as unknown as typeof fetch;
      return new PaymobAdapter(cfg, f);
    };
    const input = { paymentId: 'pay-9', tenantId: 't', amountPiasters: 19900n, cardToken: 'tok_saved' };
    it('pay timeout / network error -> unknown', async () => {
      expect(await mk(async () => { throw new DOMException('timed out', 'TimeoutError'); }).chargeToken(input)).toMatchObject({ status: 'unknown' });
      expect(await mk(async () => { throw new TypeError('fetch failed'); }).chargeToken(input)).toMatchObject({ status: 'unknown' });
    });
    it('pay 5xx and unparseable JSON -> unknown', async () => {
      expect(await mk(async () => new Response('x', { status: 502 })).chargeToken(input)).toMatchObject({ status: 'unknown' });
      expect(await mk(async () => new Response('<html>', { status: 200 })).chargeToken(input)).toMatchObject({ status: 'unknown' });
      expect(await mk(async () => new Response(JSON.stringify({ id: 3 }), { status: 200 })).chargeToken(input)).toMatchObject({ status: 'unknown' });
    });
    it('only an explicit decline is failed; a failure before the pay request (no money moved) is failed too', async () => {
      expect(await mk(async () => new Response(JSON.stringify({ success: 'false', id: 5 }))).chargeToken(input)).toMatchObject({ status: 'failed', providerTxnId: '5' });
      expect(await mk(async () => new Response(JSON.stringify({ success: false, pending: true }))).chargeToken(input)).toMatchObject({ status: 'unknown' });
      expect(await new PaymobAdapter(cfg, (async () => { throw new TypeError('down'); }) as unknown as typeof fetch).chargeToken(input)).toMatchObject({ status: 'failed' });
    });
  });

  describe('pending callbacks', () => {
    it('parses pending=true so the webhook can ignore it', () => {
      const g = new PaymobAdapter(cfg);
      expect(g.parseWebhook(JSON.stringify({ type: 'TRANSACTION', obj: { ...obj(), success: false, pending: true } }))).toMatchObject({ success: false, pending: true });
      expect(g.parseWebhook(JSON.stringify({ type: 'TRANSACTION', obj: obj() }))).toMatchObject({ pending: false });
    });
  });

  describe('queryPayment (owner-verify)', () => {
    it('posts the inquiry by merchant_order_id and parses the transaction', async () => {
      const calls: { url: string; body: Json }[] = [];
      const responses = [new Response(JSON.stringify({ token: 'auth' })), new Response(JSON.stringify(obj()))];
      const g = new PaymobAdapter(cfg, (async (url: string, init: { body: string }) => {
        calls.push({ url, body: JSON.parse(init.body) });
        return responses.shift() as Response;
      }) as unknown as typeof fetch);
      const r = await g.queryPayment('pay-1');
      expect(calls[1].url).toBe('https://accept.paymob.com/api/ecommerce/orders/transaction_inquiry');
      expect(calls[1].body).toEqual({ auth_token: 'auth', merchant_order_id: 'pay-1' });
      expect(r).toMatchObject({ kind: 'transaction', paymentId: 'pay-1', success: true, amountPiasters: 19900n });
    });
    it('returns null on 404 and throws on other errors', async () => {
      const mk = (status: number) => new PaymobAdapter(cfg, (async (url: string) =>
        url.endsWith('/tokens') ? new Response(JSON.stringify({ token: 'a' })) : new Response('', { status })) as unknown as typeof fetch);
      expect(await mk(404).queryPayment('p')).toBeNull();
      await expect(mk(500).queryPayment('p')).rejects.toThrow(/500/);
    });
  });
});
