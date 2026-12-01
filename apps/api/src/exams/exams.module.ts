import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { AnswerPhotosController } from './answer-photos.controller';
import { BankImagesController } from './bank-images.controller';
import { EssayCommands } from './essay.commands';
import { ExamFamilyReads } from './exam-family-reads.service';
import { ExamFilesController } from './exam-files.controller';
import { ExamFilesService } from './exam-files.service';
import { ExamCommands } from './exam.commands';
import { ExamResults } from './exam-results.service';
import { QuestionCommands } from './question.commands';
import { ResultCommands } from './result.commands';

@Module({
  imports: [SyncModule],
  controllers: [BankImagesController, ExamFilesController, AnswerPhotosController],
  providers: [QuestionCommands, ExamCommands, ExamFilesService, ExamResults, ResultCommands, EssayCommands, ExamFamilyReads],
  exports: [ExamFilesService, ExamResults, ExamFamilyReads],
})
export class ExamsModule {}
