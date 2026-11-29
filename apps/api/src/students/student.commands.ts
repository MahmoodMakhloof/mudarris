import { Injectable, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { UUID_RE } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection } from '../sync/commands/command.types';
import { StudentsService } from './students.service';

const patchSchema = z
  .object({
    id: z.string().regex(UUID_RE, 'must be a uuid'),
    fields: z
      .object({ name: z.string().trim().min(1).max(200).optional() })
      .strict()
      .refine((f) => Object.values(f).some((v) => v !== undefined), 'at least one field is required'),
  })
  .strict();

/** Registers the student command handlers (Task 7 extends student.patch's fields). */
@Injectable()
export class StudentCommands implements OnModuleInit {
  constructor(
    private readonly registry: CommandRegistry,
    private readonly students: StudentsService,
  ) {}

  onModuleInit(): void {
    this.registry.register({
      type: 'student.patch',
      permission: Permission.EditStudents,
      schema: patchSchema,
      apply: async (ctx, p) => {
        const s = await this.students.patch(ctx.trx, ctx.tenantId, p.id, p.fields);
        if (!s) throw new CommandRejection('not_found', 'Student not found');
        return { entityId: s.id };
      },
    });
  }
}
