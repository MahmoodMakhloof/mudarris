import { Module } from '@nestjs/common';
import { ChangesController } from './changes.controller';
import { ChangesService } from './changes.service';
import { CommandRegistry } from './commands/command.registry';
import { CommandsController } from './commands/commands.controller';
import { CommandsService } from './commands/commands.service';
import { EntityDeleteCommand } from './commands/entity-delete.command';
import { FeedRegistry } from './feed.registry';
import { NoopSyncNotifier, SYNC_NOTIFIER } from './sync-notifier';
import { SyncWriter } from './sync-writer';

@Module({
  controllers: [ChangesController, CommandsController],
  providers: [
    { provide: SYNC_NOTIFIER, useClass: NoopSyncNotifier },
    SyncWriter,
    FeedRegistry,
    ChangesService,
    CommandRegistry,
    CommandsService,
    EntityDeleteCommand,
  ],
  exports: [SyncWriter, SYNC_NOTIFIER, FeedRegistry, CommandRegistry],
})
export class SyncModule {}
