import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { BankImagesController } from './bank-images.controller';
import { ExamFilesController } from './exam-files.controller';
import { ExamFilesService } from './exam-files.service';
import { ExamCommands } from './exam.commands';
import { QuestionCommands } from './question.commands';

@Module({
  imports: [SyncModule],
  controllers: [BankImagesController, ExamFilesController],
  providers: [QuestionCommands, ExamCommands, ExamFilesService],
  exports: [ExamFilesService],
})
export class ExamsModule {}
