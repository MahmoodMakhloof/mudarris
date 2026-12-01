import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { BankImagesController } from './bank-images.controller';
import { QuestionCommands } from './question.commands';

@Module({ imports: [SyncModule], controllers: [BankImagesController], providers: [QuestionCommands] })
export class ExamsModule {}
