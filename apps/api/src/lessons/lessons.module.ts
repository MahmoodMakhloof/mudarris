import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { LessonCommands } from './lesson.commands';

@Module({ imports: [SyncModule], providers: [LessonCommands] })
export class LessonsModule {}
