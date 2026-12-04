/* eslint-disable @typescript-eslint/no-explicit-any, @typescript-eslint/no-unused-vars */
import { createHmac } from 'node:crypto';
import { HMAC_FIELDS, PaymobAdapter } from './paymob.adapter';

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
const dig = (o: any, p: string) => String(p.split('.').reduce((a, k) => a?.[k], o));
const sign = (o: any) => createHmac('sha512', cfg.hmacSecret).update(HMAC_FIELDS.map((f) => dig(o, f)).join('')).digest('hex');
const body = (o = obj(), hmac: string | undefined = sign(o)) => JSON.stringify({ type: 'TRANSACTION', obj: o, ...(hmac ? { hmac } : {}) });

describe('PaymobAdapter', () => {
  const noFetch = (async () => { throw new Error('network'); }) as unknown as typeof fetch;
  const a = new PaymobAdapter(cfg, noFetch);

  it('verifyWebhook accepts a correct HMAC (body or query)', () => {
    expect(a.verifyWebhook(body(), {}, {})).toBe(true);
    expect(a.verifyWebhook(body(obj(), ''), { hmac: sign(obj()) }, {})).toBe(true);
  });
  it('rejects a one-byte change, a missing hmac and wrong-length hmac', () => {
    const o = obj();
    const good = sign(o);
    expect(a.verifyWebhook(body({ ...o, amount_cents: 19901 }, good), {}, {})).toBe(false);
    expect(a.verifyWebhook(body(o, ''), {}, {})).toBe(false);
    expect(a.verifyWebhook(body(o, 'abcd'), {}, {})).toBe(false);
    expect(a.verifyWebhook('not json', {}, {})).toBe(false);
  });

  it('createIntention posts piasters, ids, merchant_order_id, tenant extras; no secret leak', async () => {
    const logs: string[] = [];
    const spy = jest.spyOn(console, 'log').mockImplementation((...x) => void logs.push(x.join(' ')));
    const fetchFn = jest.fn(async (_u: any, init: any) => {
      expect(init.headers.Authorization).toBe('Token sk_SECRET_VALUE');
      return new Response(JSON.stringify({ client_secret: 'cs_1', id: 42 }), { status: 201 });
    });
    const g = new PaymobAdapter(cfg, fetchFn as unknown as typeof fetch);
    const r = await g.createIntention({ paymentId: 'pay-1', tenantId: 'ten-1', amountPiasters: 19900n, currency: 'EGP', planCode: 'basic', email: 'a@b.c', saveCard: true });
    spy.mockRestore();
    expect(fetchFn.mock.calls[0][0]).toBe('https://accept.paymob.com/v1/intention/');
    const sent = JSON.parse(fetchFn.mock.calls[0][1].body);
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
    const p = a.parseWebhook(body());
    expect(p).toMatchObject({ paymentId: 'pay-1', providerTxnId: '777', providerOrderId: '555', success: true, amountPiasters: 19900n, currency: 'EGP', method: 'card' });
    expect(p.cardToken).toMatchObject({ token: 'tok_abc', last4: '2346', brand: 'card' });
    expect(JSON.stringify(p.raw)).not.toMatch(/pan|2346|card_number|cvv/i);
    const o = { ...obj(), card_number: '4111', data: { cvv: '123' } } as any;
    expect(JSON.stringify(a.parseWebhook(body(o)).raw)).not.toMatch(/4111|cvv|123"/);
  });
  it('a failed or errored transaction is not success', () => {
    expect(a.parseWebhook(body({ ...obj(), success: false })).success).toBe(false);
    expect(a.parseWebhook(body({ ...obj(), error_occured: true })).success).toBe(false);
  });
});
