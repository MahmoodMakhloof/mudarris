import { Module } from '@nestjs/common';
import { ChangesController } from './changes.controller';
import { ChangesService } from './changes.service';
import { FeedRegistry } from './feed.registry';
import { NoopSyncNotifier, SYNC_NOTIFIER } from './sync-notifier';
import { SyncWriter } from './sync-writer';

@Module({
  controllers: [ChangesController],
  providers: [{ provide: SYNC_NOTIFIER, useClass: NoopSyncNotifier }, SyncWriter, FeedRegistry, ChangesService],
  exports: [SyncWriter, SYNC_NOTIFIER, FeedRegistry],
})
export class SyncModule {}
