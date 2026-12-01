import { Module } from '@nestjs/common';
import { CLOCK } from '../common/clock';
import { ExamsModule } from '../exams/exams.module';
import { SyncModule } from '../sync/sync.module';
import { NotificationService } from './notification.service';

/** Phase 2d notifications. ExamsModule never imports this module (no cycle). */
@Module({
  imports: [SyncModule, ExamsModule],
  providers: [NotificationService, { provide: CLOCK, useValue: () => Date.now() }],
  exports: [NotificationService],
})
export class NotificationsModule {}
