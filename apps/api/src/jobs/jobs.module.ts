import { Module } from '@nestjs/common';
import { BillingModule } from '../billing/billing.module';
import { CLOCK } from '../common/clock';
import { EmailModule } from '../email/email.module';
import { NotificationsModule } from '../notifications/notifications.module';
import { BillingJob } from './billing.job';
import { BillingScheduler } from './billing.scheduler';
import { RetentionJob } from './retention.job';
import { RetentionScheduler } from './retention.scheduler';

/** Background maintenance jobs (AuditModule, DbModule and EnvModule are global). */
@Module({
  imports: [BillingModule, NotificationsModule, EmailModule],
  providers: [RetentionJob, RetentionScheduler, BillingJob, BillingScheduler, { provide: CLOCK, useValue: () => Date.now() }],
  exports: [RetentionJob, BillingJob],
})
export class JobsModule {}
