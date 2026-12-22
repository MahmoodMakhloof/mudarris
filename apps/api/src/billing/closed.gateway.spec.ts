import { ClosedGateway, PaymentsClosedError, paymentsClosed } from './closed.gateway';
import { FakeGateway } from './fake.gateway';

describe('ClosedGateway (BILLING_GATEWAY=off)', () => {
  const gw = new ClosedGateway();

  it('starts no payment and moves no money', async () => {
    await expect(gw.createIntention()).rejects.toBeInstanceOf(PaymentsClosedError);
    // `failed`, not `unknown`: nothing was sent anywhere, so there is nothing to reconcile later
    expect(await gw.chargeToken()).toEqual({ status: 'failed', providerTxnId: null, error: 'payments_closed' });
    expect(await gw.queryPayment()).toBeNull();
  });

  it('never accepts a webhook, whatever it carries', () => {
    expect(gw.verifyWebhook()).toBe(false);
    expect(() => gw.parseWebhook()).toThrow(PaymentsClosedError);
  });

  it('is told apart from a working gateway', () => {
    expect(paymentsClosed(gw)).toBe(true);
    expect(paymentsClosed(new FakeGateway())).toBe(false);
  });
});
