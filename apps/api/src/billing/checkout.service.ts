import { Inject, Injectable } from '@nestjs/common';
import { z } from 'zod';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { newId } from '../common/ids';
import { BILLING_STORE, type BillingStore, type PaymentRow } from './billing.store';
import { paymentsClosed } from './closed.gateway';
import { PAYMENT_GATEWAY, type PaymentGateway } from './payment-gateway';
import { PLAN_CODES, PLANS, planPrice, type BillingInterval, type PlanCode } from './plans';
import { toPiasters } from './piasters';
import { SUBSCRIPTION_SERVICE_NOW } from './billing.tokens';
import { SubscriptionService, USAGE_COUNTER, type UsageCounter } from './subscription.service';

/** `.strict()`: a client-sent `amount` (or anything else) is a 400, never ignored silently. */
export const checkoutSchema = z.object({ planCode: z.enum(PLAN_CODES as [PlanCode, ...PlanCode[]]), interval: z.enum(['month', 'year']) }).strict();

/** A second checkout for the same plan within this window reuses the pending payment. */
export const PENDING_REUSE_MS = 30 * 60_000;

const RANK: Record<PlanCode, number> = { basic: 0, pro: 1, center: 2 };

@Injectable()
export class CheckoutService {
  constructor(
    @Inject(BILLING_STORE) private readonly store: BillingStore,
    @Inject(PAYMENT_GATEWAY) private readonly gateway: PaymentGateway,
    private readonly subs: SubscriptionService,
    @Inject(USAGE_COUNTER) private readonly usage: UsageCounter,
    @Inject(SUBSCRIPTION_SERVICE_NOW) private readonly now: () => Date,
  ) {}

  async start(actor: AccessClaims, body: { planCode: PlanCode; interval: BillingInterval }): Promise<{ checkoutUrl: string; paymentId: string }> {
    if (actor.role !== 'owner') throw apiError(403, 'forbidden');
    // BILLING_GATEWAY=off: say so before anything is written (no payment row, no lock).
    if (paymentsClosed(this.gateway)) throw apiError(503, 'payments_closed', 'Payments are not open yet');
    const parsed = checkoutSchema.safeParse(body);
    if (!parsed.success) throw apiError(400, 'validation_failed', parsed.error.issues.map((i) => `${i.path.join('.') || 'body'}: ${i.message}`).join('; '));
    const { planCode, interval } = parsed.data;
    const tenantId = actor.tid;

    // Tenant request path: normal tenant context, not the platform bypass.
    const prep = await this.store.tenant(tenantId, async (trx) => {
      // One checkout at a time per tenant: the read-then-insert below must not interleave.
      await this.store.lockCheckout(trx, tenantId);
      const state = await this.subs.getForTenant(trx, tenantId);
      const subscriptionId = await this.store.subscriptionId(trx, tenantId);
      if (!subscriptionId) throw apiError(404, 'subscription_not_found');

      // Limits are students and assistants only; a target below current usage cannot be bought.
      const limits = PLANS[planCode];
      const u = await this.usage.count(trx, tenantId);
      if ((limits.maxStudents !== null && u.students > limits.maxStudents) || u.assistants > limits.maxAssistants) {
        throw apiError(409, 'plan_change_blocked');
      }

      let kind: PaymentRow['kind'] = 'initial';
      if (state.status === 'active') {
        if (RANK[planCode] < RANK[state.planCode]) throw apiError(409, 'plan_change_not_allowed');
        const higher = RANK[planCode] > RANK[state.planCode] || (planCode === state.planCode && state.interval === 'month' && interval === 'year');
        kind = higher ? 'upgrade' : 'renewal';
      } else if (state.status === 'past_due') kind = 'renewal';

      const existing = await this.store.findRecentPending(trx, { tenantId, planCode, interval, kind, since: new Date(this.now().getTime() - PENDING_REUSE_MS) });
      if (existing?.checkoutUrl) return { reuse: { checkoutUrl: existing.checkoutUrl, paymentId: existing.id } };
      // A pending row without a link is still being created by another request: never open a second intention for it.
      if (existing) throw apiError(409, 'checkout_in_progress');

      const email = await this.store.ownerEmail(trx, tenantId);
      if (!email) throw apiError(409, 'owner_email_missing');
      // Amount always from PLANS, never from the client.
      const amountEgp = planPrice(planCode, interval);
      const paymentId = newId();
      await this.store.insertPayment(trx, { id: paymentId, tenantId, subscriptionId, kind, planCode, interval, amountEgp, checkoutUrl: null });
      return { reuse: null, paymentId, amountEgp, email };
    });
    if (prep.reuse) return prep.reuse;

    let intention: { checkoutUrl: string; providerOrderId: string };
    try {
      intention = await this.gateway.createIntention({
        paymentId: prep.paymentId, tenantId, amountPiasters: toPiasters(prep.amountEgp), currency: 'EGP', planCode, email: prep.email, saveCard: true,
      });
    } catch {
      await this.store.tenant(tenantId, (trx) => this.store.updatePayment(trx, prep.paymentId, { status: 'failed', error: 'gateway_error' }));
      throw apiError(502, 'gateway_unavailable');
    }
    // providerOrderId here is the intention id; the real order id arrives in the callbacks.
    await this.store.tenant(tenantId, (trx) =>
      this.store.updatePayment(trx, prep.paymentId, { providerOrderId: intention.providerOrderId, raw: { checkout_url: intention.checkoutUrl } }),
    );
    return { checkoutUrl: intention.checkoutUrl, paymentId: prep.paymentId };
  }
}
