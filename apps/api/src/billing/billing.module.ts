import { Module } from '@nestjs/common';
import { ENV, type Env } from '../config/env.module';
import { NotificationsModule } from '../notifications/notifications.module';
import { SyncModule } from '../sync/sync.module';
import { BILLING_READ_REPO, KyselyBillingReadRepo } from './billing-read.repo';
import { BillingController } from './billing.controller';
import { BillingSummaryFeed } from './billing-summary.feed';
import { PLAN_CATALOG, PlanCatalogModule, type PlanCatalog } from './plan-catalog';
import { PlanLimitsService } from './plan-limits.service';
import { StudentLimitGuard } from './student-limit.guard';
import { BILLING_STORE, KyselyBillingStore } from './billing.store';
import { BILLING_ENC_KEY_TOKEN, REFERRAL_REPO, SUBSCRIPTION_SERVICE_NOW } from './billing.tokens';
import { CheckoutController } from './checkout.controller';
import { CheckoutService } from './checkout.service';
import { ClosedGateway } from './closed.gateway';
import { FakeGateway } from './fake.gateway';
import { KyselyReferralRepo } from './referral.repo';
import { ReferralController } from './referral.controller';
import { ReferralService } from './referral.service';
import { KYSELY } from '../db/kysely';
import type { Kysely } from 'kysely';
import type { DB } from '../db/schema';
import { PaymobAdapter } from './paymob/paymob.adapter';
import { PAYMENT_GATEWAY, type PaymentGateway } from './payment-gateway';
import { OnboardingModule } from './onboarding.module';
import { PaymentSucceededHooks } from './payment-hooks';
import { KyselySubscriptionRepo, KyselyUsageCounter } from './subscription.repo';
import { SUBSCRIPTION_REPO, SubscriptionService, USAGE_COUNTER, type SubscriptionRepo, type UsageCounter } from './subscription.service';
import { WebhookController } from './webhook.controller';
import { WebhookService } from './webhook.service';

@Module({
  imports: [SyncModule, NotificationsModule, OnboardingModule, PlanCatalogModule],
  controllers: [BillingController, CheckoutController, WebhookController, ReferralController],
  providers: [
    { provide: BILLING_STORE, useClass: KyselyBillingStore },
    { provide: SUBSCRIPTION_REPO, useClass: KyselySubscriptionRepo },
    { provide: BILLING_READ_REPO, useClass: KyselyBillingReadRepo },
    { provide: USAGE_COUNTER, useClass: KyselyUsageCounter },
    { provide: SUBSCRIPTION_SERVICE_NOW, useValue: () => new Date() },
    {
      provide: BILLING_ENC_KEY_TOKEN,
      inject: [ENV],
      useFactory: (env: Env): Buffer | null => (env.BILLING_ENC_KEY ? Buffer.from(env.BILLING_ENC_KEY, 'base64') : null),
    },
    {
      provide: PAYMENT_GATEWAY,
      inject: [ENV],
      useFactory: (env: Env): PaymentGateway =>
        env.BILLING_GATEWAY === 'paymob'
          ? new PaymobAdapter({
              apiKey: env.PAYMOB_API_KEY!,
              secretKey: env.PAYMOB_SECRET_KEY!,
              publicKey: env.PAYMOB_PUBLIC_KEY!,
              hmacSecret: env.PAYMOB_HMAC_SECRET!,
              integrationIds: { card: env.PAYMOB_INTEGRATION_ID_CARD!, wallet: env.PAYMOB_INTEGRATION_ID_WALLET!, instapay: env.PAYMOB_INTEGRATION_ID_INSTAPAY! },
            })
          : env.BILLING_GATEWAY === 'off'
            ? new ClosedGateway()
            : new FakeGateway(),
    },
    {
      provide: SubscriptionService,
      inject: [SUBSCRIPTION_REPO, USAGE_COUNTER, PLAN_CATALOG],
      useFactory: (repo: SubscriptionRepo, usage: UsageCounter, plans: PlanCatalog) => new SubscriptionService(repo, usage, plans),
    },
    { provide: REFERRAL_REPO, inject: [KYSELY], useFactory: (db: Kysely<DB>) => new KyselyReferralRepo(db) },
    ReferralService,
    PaymentSucceededHooks,
    PlanLimitsService,
    StudentLimitGuard,
    BillingSummaryFeed,
    CheckoutService,
    WebhookService,
  ],
  exports: [OnboardingModule, PlanCatalogModule, ReferralService, WebhookService, BILLING_ENC_KEY_TOKEN, SubscriptionService, PlanLimitsService, StudentLimitGuard, PaymentSucceededHooks, PAYMENT_GATEWAY, BILLING_STORE, USAGE_COUNTER, SUBSCRIPTION_REPO, SUBSCRIPTION_SERVICE_NOW],
})
export class BillingModule {}
