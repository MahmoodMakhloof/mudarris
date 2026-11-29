import { Injectable, OnModuleInit } from '@nestjs/common';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { FeedRegistry } from '../sync/feed.registry';
import { sessionHandlers } from './session-commands';

/** attendance.mark / attendance.clear + the `attendance` feed entity (rows keyed by (student, group, date)). */
@Injectable()
export class AttendanceCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
  ) {}

  onModuleInit(): void {
    const h = sessionHandlers({
      kind: 'attendance',
      statuses: ['present', 'absent', 'late'],
      markPermission: Permission.MarkAttendance,
      viewPermission: Permission.ViewAttendance,
    });
    this.feed.register(h.feed);
    this.commands.register(h.mark);
    this.commands.register(h.clear);
  }
}
