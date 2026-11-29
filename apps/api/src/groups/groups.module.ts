import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { GroupCommands } from './group.commands';
import { GroupsController } from './groups.controller';
import { GroupsService } from './groups.service';

@Module({
  imports: [SyncModule],
  controllers: [GroupsController],
  providers: [GroupsService, GroupCommands],
})
export class GroupsModule {}
