import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { AttendanceCommands } from './attendance.commands';
import { HomeworkCommands } from './homework.commands';

@Module({ imports: [SyncModule], providers: [AttendanceCommands, HomeworkCommands] })
export class SessionsModule {}
