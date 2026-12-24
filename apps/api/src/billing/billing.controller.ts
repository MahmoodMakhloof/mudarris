import { Body, Controller, Get, Inject, Post, Req } from '@nestjs/common';
import { z } from 'zod';
import { Public } from '../auth/public.decorator';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { parseBody } from '../common/validate';
import { AuthenticatedOnly } from '../permissions/require-permission.decorator';
import { BILLING_READ_REPO, type BillingReadRepo } from './billing-read.repo';
import { BILLING_STORE, type BillingStore } from './billing.store';
import { SUBSCRIPTION_SERVICE_NOW } from './billing.tokens';
import { paymentsClosed } from './closed.gateway';
import { OnboardingService } from './onboarding.service';
import { requireOwner } from './owner';
import { PAYMENT_GATEWAY, type PaymentGateway } from './payment-gateway';
import { PLAN_CATALOG, type PlanCatalog } from './plan-catalog';
import { PlanLimitsService } from './plan-limits.service';
import { daysLeftUntil, type SubState } from './subscription-machine';
import { SubscriptionService, type Trx } from './subscription.service';

const autoRenewBody = z.object({ enabled: z.boolean() }).strict();
const emptyBody = z.object({}).strict();

const PAYMENTS_LIMIT = 100;

/**
 * Billing reads and settings. `GET /billing/referral` lives in ReferralController and `POST /billing/checkout`
 * in CheckoutController (one route each). Card token, fingerprint and payment `raw` are never selected.
 */
@Controller('billing')
export class BillingController {
  constructor(
    @Inject(BILLING_STORE) private readonly store: BillingStore,
    @Inject(BILLING_READ_REPO) private readonly read: BillingReadRepo,
    private readonly subs: SubscriptionService,
    private readonly limits: PlanLimitsService,
    private readonly onboarding: OnboardingService,
    @Inject(PLAN_CATALOG) private readonly catalog: PlanCatalog,
    @Inject(SUBSCRIPTION_SERVICE_NOW) private readonly now: () => Date,
    @Inject(PAYMENT_GATEWAY) private readonly gateway: PaymentGateway,
  ) {}

  @AuthenticatedOnly()
  @Get('subscription')
  subscription(@Req() req: { user: AccessClaims }) {
    return this.store.tenant(req.user.tid, (trx) => this.view(trx, req.user));
  }

  /**
   * The plans on sale, cheapest first, for the app's plan sheet and the website's pricing page. `pricesPublic` is the
   * admin's switch for the website; `trial.planName` is null when new trials are on a plan that is not on sale.
   */
  @Public()
  @Get('plans')
  plans() {
    return this.store.anon(async (trx) => {
      const settings = await this.catalog.settings(trx);
      const onSale = (await this.catalog.all(trx)).filter((p) => p.visible);
      return {
        plans: onSale.map((p) => ({
          code: p.code, nameAr: p.nameAr, tagline: p.tagline, recommended: p.recommended, priceMonthEgp: p.priceMonthEgp, priceYearEgp: p.priceYearEgp,
          maxStudents: p.maxStudents, maxAssistants: p.maxAssistants,
        })),
        trial: { days: settings.trialDays, planName: onSale.find((p) => p.code === settings.trialPlanCode)?.nameAr ?? null },
        pricesPublic: settings.pricesPublic,
      };
    });
  }

  @AuthenticatedOnly()
  @Get('payments')
  async payments(@Req() req: { user: AccessClaims }) {
    requireOwner(req.user);
    return { payments: await this.store.tenant(req.user.tid, (trx) => this.read.payments(trx, req.user.tid, PAYMENTS_LIMIT)) };
  }

  /** What the owner's home asks for: what is left to set up, and whether there is anything to subscribe to yet. */
  @AuthenticatedOnly()
  @Get('onboarding')
  async onboardingChecklist(@Req() req: { user: AccessClaims }) {
    return { items: await this.store.tenant(req.user.tid, (trx) => this.onboarding.checklist(trx, req.user.tid)), paymentsOpen: this.paymentsOpen };
  }

  @AuthenticatedOnly()
  @Post('auto-renew')
  async autoRenew(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    requireOwner(req.user);
    const { enabled } = parseBody(autoRenewBody, body);
    return this.store.tenant(req.user.tid, async (trx) => {
      if (enabled && !(await this.read.cardDisplay(trx, req.user.tid))) throw apiError(409, 'no_saved_card');
      await this.subs.setAutoRenew(trx, req.user.tid, enabled);
      return this.view(trx, req.user);
    });
  }

  @AuthenticatedOnly()
  @Post('cancel')
  async cancel(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    requireOwner(req.user);
    parseBody(emptyBody, body ?? {});
    return this.store.tenant(req.user.tid, async (trx) => {
      // A suspended tenant has nothing left to cancel: no-op 200 (the service would 409 for any non-active state).
      const s = await this.subs.getForTenant(trx, req.user.tid);
      if (s.status !== 'suspended') await this.subs.cancelAtPeriodEnd(trx, req.user.tid);
      return this.view(trx, req.user);
    });
  }

  @AuthenticatedOnly()
  @Post('resume')
  async resume(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    requireOwner(req.user);
    parseBody(emptyBody, body ?? {});
    return this.store.tenant(req.user.tid, async (trx) => {
      await this.subs.resume(trx, req.user.tid);
      return this.view(trx, req.user);
    });
  }

  private async view(trx: Trx, actor: AccessClaims) {
    const tenantId = actor.tid;
    const s = await this.subs.getForTenant(trx, tenantId);
    const [usage, lim] = await Promise.all([this.limits.usage(trx, tenantId), this.limits.limitsFor(trx, tenantId)]);
    const out: Record<string, unknown> = {
      status: s.status,
      planCode: s.planCode,
      planName: lim.planName,
      interval: s.interval,
      trialEndsAt: s.trialEndsAt ? s.trialEndsAt.toISOString() : null,
      currentPeriodEnd: s.currentPeriodEnd ? s.currentPeriodEnd.toISOString() : null,
      pastDueSince: s.pastDueSince ? s.pastDueSince.toISOString() : null,
      daysLeft: this.daysLeft(s),
      paymentsOpen: this.paymentsOpen,
      autoRenew: s.autoRenew,
      cancelAtPeriodEnd: s.cancelAtPeriodEnd,
      paymentMethod: s.paymentMethod,
      creditMonths: s.creditMonths,
      usage: { students: usage.students, assistants: usage.assistants },
      limits: { maxStudents: lim.maxStudents, maxAssistants: lim.maxAssistants },
    };
    // Owner-only: card display fields (never the token).
    if (actor.role === 'owner') {
      const card = await this.read.cardDisplay(trx, tenantId);
      if (card) out.card = { last4: card.last4, brand: card.brand };
    }
    return out;
  }

  /**
   * False while the platform takes no payments (BILLING_GATEWAY=off): no trial ends then, so the app neither counts its days
   * down nor offers a subscription that nobody can pay for.
   */
  private get paymentsOpen(): boolean {
    return !paymentsClosed(this.gateway);
  }

  /** Days left of the paid period (or trial) after today; 0 on its last day. */
  private daysLeft(s: SubState): number | null {
    const end = s.status === 'trial' ? s.trialEndsAt : s.currentPeriodEnd;
    if (!end) return null;
    return daysLeftUntil(this.now(), end);
  }
}
