import { Module } from '@nestjs/common';
import { NoopSyncNotifier, SYNC_NOTIFIER } from './sync-notifier';
import { SyncWriter } from './sync-writer';

@Module({
  providers: [{ provide: SYNC_NOTIFIER, useClass: NoopSyncNotifier }, SyncWriter],
  exports: [SyncWriter, SYNC_NOTIFIER],
})
export class SyncModule {}
