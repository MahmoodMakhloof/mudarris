import { Injectable, OnModuleInit } from '@nestjs/common';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { FeedRegistry } from '../sync/feed.registry';
import { sessionHandlers } from './session-commands';

/** homework.mark / homework.clear + the `homework` feed entity (rows keyed by (student, group, date)). */
@Injectable()
export class HomeworkCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
  ) {}

  onModuleInit(): void {
    const h = sessionHandlers({
      kind: 'homework',
      statuses: ['not_submitted', 'done', 'not_done', 'late'],
      markPermission: Permission.MarkHomework,
      viewPermission: Permission.ViewHomework,
    });
    this.feed.register(h.feed);
    this.commands.register(h.mark);
    this.commands.register(h.clear);
  }
}
