import { Module } from '@nestjs/common';
import { CLOCK } from '../common/clock';
import { SyncModule } from '../sync/sync.module';
import { AnswerPhotosController } from './answer-photos.controller';
import { BankImagesController } from './bank-images.controller';
import { EssayCommands } from './essay.commands';
import { ExamFamilyReads } from './exam-family-reads.service';
import { ExamFilesController } from './exam-files.controller';
import { ExamFilesService } from './exam-files.service';
import { ExamCommands } from './exam.commands';
import { ExamResults } from './exam-results.service';
import { FamilyExamsAdapter } from './family-exams.source';
import { LanSecretController } from './lan-secret.controller';
import { LanSecretService } from './lan-secret.service';
import { QuestionCommands } from './question.commands';
import { ResultCommands } from './result.commands';
import { ResultsSummaryController } from './results-summary.controller';

@Module({
  imports: [SyncModule],
  controllers: [BankImagesController, ExamFilesController, AnswerPhotosController, LanSecretController, ResultsSummaryController],
  providers: [QuestionCommands, ExamCommands, ExamFilesService, ExamResults, ResultCommands, EssayCommands, ExamFamilyReads, FamilyExamsAdapter, LanSecretService, { provide: CLOCK, useValue: () => Date.now() }],
  exports: [ExamFilesService, ExamResults, ExamFamilyReads, FamilyExamsAdapter, LanSecretService],
})
export class ExamsModule {}
