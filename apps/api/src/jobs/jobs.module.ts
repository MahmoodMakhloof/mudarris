import { Module } from '@nestjs/common';
import { BillingModule } from '../billing/billing.module';
import { KyselyLifecycleStore, LIFECYCLE_STORE } from '../billing/lifecycle/lifecycle.store';
import { CLOCK } from '../common/clock';
import { EmailModule } from '../email/email.module';
import { NotificationsModule } from '../notifications/notifications.module';
import { PrivacyModule } from '../privacy/privacy.module';
import { BillingJob } from './billing.job';
import { BillingScheduler } from './billing.scheduler';
import { LifecycleJob } from './lifecycle.job';
import { RetentionJob } from './retention.job';
import { RetentionScheduler } from './retention.scheduler';

/** Background maintenance jobs (AuditModule, DbModule and EnvModule are global). */
@Module({
  imports: [BillingModule, NotificationsModule, EmailModule, PrivacyModule],
  providers: [RetentionJob, RetentionScheduler, BillingJob, BillingScheduler, LifecycleJob, { provide: LIFECYCLE_STORE, useClass: KyselyLifecycleStore }, { provide: CLOCK, useValue: () => Date.now() }],
  exports: [RetentionJob, BillingJob, LifecycleJob],
})
export class JobsModule {}
