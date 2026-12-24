import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { AttendanceCommands } from './attendance.commands';
import { ClassCommands } from './class.commands';
import { HomeworkCommands } from './homework.commands';

@Module({ imports: [SyncModule], providers: [AttendanceCommands, HomeworkCommands, ClassCommands] })
export class SessionsModule {}
