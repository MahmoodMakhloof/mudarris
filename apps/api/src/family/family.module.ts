import { Module } from '@nestjs/common';
import { BillingModule } from '../billing/billing.module';
import { ExamsModule } from '../exams/exams.module';
import { NotificationsModule } from '../notifications/notifications.module';
import { FamilyExamsAdapter } from '../exams/family-exams.source';
import { FAMILY_EXAMS_SOURCE } from './exams.source';
import { FAMILY_READS_ALLOWED, FamilyAuthGuard, familyReadsAllowed } from './family-auth.guard';
import { CLOCK } from '../common/clock';
import { FamilyEtagInterceptor } from './family-etag.interceptor';
import { FamilyLanCredentialsThrottleGuard } from './family-lan-credentials.throttle';
import { FamilyReadService } from './family-read.service';
import { FamilyReadThrottleGuard } from './family-read.throttle';
import { FamilyController } from './family.controller';
import { FamilyExamLanController } from './family-exam-lan.controller';
import { FamilyNotificationsController } from './family-notifications.controller';
import { FamilyWriteThrottleGuard } from './family-write.throttle';
import { FamilyRedeemController } from './family-redeem.controller';
import { FamilyService } from './family.service';
import { RedeemThrottleGuard } from './redeem-throttle.guard';

@Module({
  // R1: exams come from Phase 2c's adapter over ExamFamilyReads (the single visibility gate).
  // NotificationsModule: InboxService for the notification routes (it never imports FamilyModule).
  imports: [ExamsModule, NotificationsModule, BillingModule],
  controllers: [FamilyRedeemController, FamilyController, FamilyNotificationsController, FamilyExamLanController],
  providers: [FamilyService, FamilyReadService, FamilyAuthGuard, FamilyReadThrottleGuard, FamilyWriteThrottleGuard, FamilyLanCredentialsThrottleGuard, FamilyEtagInterceptor, RedeemThrottleGuard, { provide: FAMILY_READS_ALLOWED, useValue: familyReadsAllowed }, { provide: FAMILY_EXAMS_SOURCE, useExisting: FamilyExamsAdapter }, { provide: CLOCK, useValue: () => Date.now() }],
})
export class FamilyModule {}
