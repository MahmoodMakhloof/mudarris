import { Module } from '@nestjs/common';
import { AuthModule } from '../auth/auth.module';
import { ChangesController } from './changes.controller';
import { ChangesService } from './changes.service';
import { CommandRegistry } from './commands/command.registry';
import { CommandsController } from './commands/commands.controller';
import { CommandsService } from './commands/commands.service';
import { EntityDeleteCommand } from './commands/entity-delete.command';
import { FeedRegistry } from './feed.registry';
import { SYNC_NOTIFIER } from './sync-notifier';
import { SyncWriter } from './sync-writer';
import { RedisSyncNotifier } from './ws/redis-sync-notifier';
import { SyncGateway } from './ws/sync.gateway';
import { SyncHub } from './ws/sync-hub';

@Module({
  imports: [AuthModule],
  controllers: [ChangesController, CommandsController],
  providers: [
    { provide: SYNC_NOTIFIER, useClass: RedisSyncNotifier },
    SyncHub,
    SyncGateway,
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
