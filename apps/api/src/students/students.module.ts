import { Module } from '@nestjs/common';
import { BillingModule } from '../billing/billing.module';
import { AccessCodesModule } from '../access-codes/access-codes.module';
import { SyncModule } from '../sync/sync.module';
import { StudentCommands } from './student.commands';
import { StudentsController } from './students.controller';
import { StudentsFeed } from './students.feed';
import { StudentsService } from './students.service';

@Module({
  imports: [AccessCodesModule, SyncModule, BillingModule],
  controllers: [StudentsController],
  providers: [StudentsService, StudentsFeed, StudentCommands],
  exports: [StudentsService],
})
export class StudentsModule {}
