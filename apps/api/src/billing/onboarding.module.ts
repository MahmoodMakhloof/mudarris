import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { OnboardingHooks } from './onboarding.hooks';
import { OnboardingService } from './onboarding.service';
import { KyselyUsageCounter } from './subscription.repo';
import { USAGE_COUNTER } from './subscription.service';

/**
 * Standalone (not inside BillingModule) so money/access-codes/family can import it without a
 * cycle: BillingModule -> NotificationsModule -> MoneyModule. Only depends on SyncModule.
 */
@Module({
  imports: [SyncModule],
  providers: [{ provide: USAGE_COUNTER, useClass: KyselyUsageCounter }, OnboardingService, OnboardingHooks],
  exports: [OnboardingService],
})
export class OnboardingModule {}
