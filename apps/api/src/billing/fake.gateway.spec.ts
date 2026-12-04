import { FakeGateway } from './fake.gateway';

describe('FakeGateway', () => {
  it('webhookFor verifies and parses back to the same ids and amount', async () => {
    const g = new FakeGateway();
    await g.createIntention({ paymentId: 'p1', tenantId: 't', amountPiasters: 19900n, currency: 'EGP', planCode: 'basic', email: 'a@b.c', saveCard: false });
    const body = g.webhookFor('p1', { success: true, txnId: 'tx9' });
    expect(g.verifyWebhook(body)).toBe(true);
    const p = g.parseWebhook(body) as Extract<ReturnType<FakeGateway['parseWebhook']>, { kind: 'transaction' }>;
    expect(p).toMatchObject({ paymentId: 'p1', providerTxnId: 'tx9', success: true, amountPiasters: 19900n, currency: 'EGP' });
    expect((g.parseWebhook(g.webhookFor('p1', { success: false, amount: 5n })) as { amountPiasters: bigint }).amountPiasters).toBe(5n);
  });
  it('rejects tampering and missing hmac', () => {
    const g = new FakeGateway();
    const body = g.webhookFor('p1', { success: false, amount: 100n });
    expect(g.verifyWebhook(body.replace('"success":false', '"success":true'))).toBe(false);
    expect(g.verifyWebhook('{"paymentId":"p1"}')).toBe(false);
    expect(g.verifyWebhook('nope')).toBe(false);
  });
  it('token callback verifies, tamper fails, parses to kind token', () => {
    const g = new FakeGateway();
    const body = g.tokenWebhookFor('p1', { token: 'tk', last4: '1111' });
    expect(g.verifyWebhook(body)).toBe(true);
    expect(g.verifyWebhook(body.replace('"tk"', '"tx"'))).toBe(false);
    expect(g.parseWebhook(body)).toMatchObject({ kind: 'token', paymentId: 'p1', cardToken: { token: 'tk', last4: '1111' } });
  });
  it('records calls and returns nextChargeResult', async () => {
    const g = new FakeGateway();
    g.nextChargeResult = { status: 'failed', providerTxnId: null, error: 'x' };
    expect((await g.chargeToken({ paymentId: 'p', tenantId: 't', amountPiasters: 1n, cardToken: 'c' })).status).toBe('failed');
    expect(g.calls.map((c) => c.method)).toEqual(['chargeToken']);
  });
});
