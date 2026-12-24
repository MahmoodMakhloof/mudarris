import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import { zUuid } from '../common/uuid';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection } from '../sync/commands/command.types';

const schema = z.object({ id: zUuid }).strict();

/**
 * student.erase: deletes a student and forgets who he was (0044). His name, numbers, attendance, results and codes go; his
 * invoices and payments stay without a name. Works on a deleted student too. Only the owner, because nothing brings it back.
 * The photos he handed in are removed by the retention job.
 */
@Injectable()
export class EraseCommands implements OnModuleInit {
  constructor(private readonly commands: CommandRegistry) {}

  onModuleInit(): void {
    this.commands.register({
      type: 'student.erase',
      permission: 'owner',
      schema,
      apply: async (ctx, p) => {
        const { rows } = await sql<{ erased: boolean }>`select erase_student(${p.id}::uuid) as erased`.execute(ctx.trx);
        if (!rows[0]?.erased) throw new CommandRejection('not_found', 'Student not found');
        await ctx.audit.record(ctx.trx, {
          tenantId: ctx.tenantId,
          actorType: 'staff',
          actorId: ctx.actor.sub,
          action: 'student.erased',
          entity: 'student',
          entityId: p.id,
        });
        return { entityId: p.id };
      },
    });
  }
}
