import { Logger, Module } from '@nestjs/common';
import { CLOCK } from '../common/clock';
import { ENV, type Env } from '../config/env.module';
import { ExamsModule } from '../exams/exams.module';
import { MoneyModule } from '../money/money.module';
import { SyncModule } from '../sync/sync.module';
import { ClassNotifier } from './class-notifier';
import { DailySummaryJob } from './daily-summary.job';
import { FamilyEveningScheduler } from './family-evening.scheduler';
import { FeeReminderJob } from './fee-reminder.job';
import { DevicesController } from './devices.controller';
import { ExamResultNotifier } from './exam-result-notifier';
import { EXAM_RESULTS_SOURCE, ExamFamilyResultsSource } from './exam-results.source';
import { InboxService } from './inbox.service';
import { NotificationHooks } from './notification.hooks';
import { NotificationService } from './notification.service';
import { FcmHttpV1Sender, type FcmServiceAccount } from './push/fcm-sender';
import { LogPushSender } from './push/log-sender';
import { PUSH_SENDER, type PushSender } from './push/push-sender';
import { PushScheduler } from './push-scheduler';
import { PushWorker } from './push-worker';
import { StaffAlertsController } from './staff-alerts.controller';
import { StaffNotificationWriteThrottleGuard } from './staff-write.throttle';

/** PUSH_PROVIDER=fcm -> FCM HTTP v1 (env validation guarantees the service account parses); else the log sender. */
function pushSenderFactory(env: Env): PushSender {
  if (env.PUSH_PROVIDER === 'fcm') {
    const sa = JSON.parse(Buffer.from(env.FCM_SERVICE_ACCOUNT_B64!, 'base64').toString('utf8')) as FcmServiceAccount;
    return new FcmHttpV1Sender({ project_id: sa.project_id, client_email: sa.client_email, private_key: sa.private_key });
  }
  if (env.NODE_ENV === 'production') {
    new Logger('NotificationsModule').warn('PUSH_PROVIDER=log in production: push notifications are logged, not delivered');
  }
  return new LogPushSender();
}

/** Phase 2d notifications. ExamsModule and MoneyModule never import this module (no cycle). */
@Module({
  imports: [SyncModule, ExamsModule, MoneyModule],
  controllers: [StaffAlertsController, DevicesController],
  providers: [
    InboxService,
    StaffNotificationWriteThrottleGuard,
    NotificationService,
    NotificationHooks,
    ClassNotifier,
    ExamResultNotifier,
    PushWorker,
    PushScheduler,
    DailySummaryJob,
    FeeReminderJob,
    FamilyEveningScheduler,
    { provide: EXAM_RESULTS_SOURCE, useClass: ExamFamilyResultsSource },
    { provide: PUSH_SENDER, inject: [ENV], useFactory: pushSenderFactory },
    { provide: CLOCK, useValue: () => Date.now() },
  ],
  exports: [NotificationService, ExamResultNotifier, PushWorker, PUSH_SENDER, InboxService, DailySummaryJob, FeeReminderJob],
})
export class NotificationsModule {}
