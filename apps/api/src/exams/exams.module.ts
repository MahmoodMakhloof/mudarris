import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { BankImagesController } from './bank-images.controller';
import { ExamFilesController } from './exam-files.controller';
import { ExamFilesService } from './exam-files.service';
import { ExamCommands } from './exam.commands';
import { ExamResults } from './exam-results.service';
import { QuestionCommands } from './question.commands';
import { ResultCommands } from './result.commands';

@Module({
  imports: [SyncModule],
  controllers: [BankImagesController, ExamFilesController],
  providers: [QuestionCommands, ExamCommands, ExamFilesService, ExamResults, ResultCommands],
  exports: [ExamFilesService, ExamResults],
})
export class ExamsModule {}
