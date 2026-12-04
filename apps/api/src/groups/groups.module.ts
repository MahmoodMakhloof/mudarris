import { Module } from '@nestjs/common';
import { BillingModule } from '../billing/billing.module';
import { SyncModule } from '../sync/sync.module';
import { GroupCommands } from './group.commands';
import { GroupsController } from './groups.controller';
import { GroupsService } from './groups.service';

@Module({
  imports: [SyncModule, BillingModule],
  controllers: [GroupsController],
  providers: [GroupsService, GroupCommands],
})
export class GroupsModule {}
