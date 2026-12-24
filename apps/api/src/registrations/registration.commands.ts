import { Injectable, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { zUuid } from '../common/uuid';
import { StudentLimitGuard } from '../billing/student-limit.guard';
import { Permission } from '../permissions/permission.enum';
import { auditTerms, touchesTerms } from '../students/student-terms';
import { studentCreateSchema } from '../students/student.commands';
import { StudentsService } from '../students/students.service';
import { ConsentService } from '../consent/consent.service';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';
import type { Selectable } from 'kysely';
import type { PendingRegistrationsTable } from '../db/schema';

const dismissSchema = z.object({ id: zUuid }).strict();
const convertSchema = z
  .object({ id: zUuid, student: studentCreateSchema.partial({ id: true, cardCode: true }) })
  .strict();

type Row = Selectable<PendingRegistrationsTable>;
export const registrationView = (r: Row) => ({
  id: r.id,
  name: r.name,
  gradeYear: r.grade_year,
  phone: r.phone,
  parentPhone: r.parent_phone,
  areaName: r.area_name,
  exemptionReason: r.exemption_reason,
  // The group he asked for on the form; null: any (0052).
  groupId: r.group_id,
  submittedAt: r.submitted_at,
  // Who agreed on the form, when guardians are asked (0043); the student gets the consent when the request is accepted.
  guardianName: r.guardian_name,
});

/** The `pending_registrations` feed entity and its dismiss / convert commands. */
@Injectable()
export class RegistrationCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
    private readonly students: StudentsService,
    private readonly limit: StudentLimitGuard,
    private readonly consent: ConsentService,
  ) {}

  onModuleInit(): void {
    this.feed.register({
      entity: 'pending_registrations',
      permission: Permission.ViewStudents,
      load: async (trx, ids) => {
        const rows = await trx.selectFrom('pending_registrations').selectAll().where('id', 'in', ids).execute();
        return new Map(rows.map((r) => [r.id, registrationView(r)]));
      },
    });

    this.commands.register({
      type: 'pending_registration.dismiss',
      permission: Permission.EditStudents,
      schema: dismissSchema,
      apply: async (ctx, p) => {
        const gone = await ctx.trx.deleteFrom('pending_registrations').where('id', '=', p.id).returningAll().executeTakeFirst();
        if (!gone) throw new CommandRejection('not_found', 'Registration not found');
        await ctx.audit.record(ctx.trx, {
          tenantId: ctx.tenantId,
          actorType: 'staff',
          actorId: ctx.actor.sub,
          action: 'pending_registration.dismissed',
          entity: 'pending_registration',
          entityId: p.id,
          data: { before: registrationView(gone) },
        });
        return { entityId: p.id };
      },
    });

    this.commands.register({
      type: 'pending_registration.convert',
      permission: Permission.EditStudents,
      schema: convertSchema,
      apply: async (ctx, p) => {
        const reg = await ctx.trx
          .selectFrom('pending_registrations')
          .select(['id', 'guardian_name', 'consent_version', 'submitted_at'])
          .where('id', '=', p.id)
          .executeTakeFirst();
        if (!reg) throw new CommandRejection('not_found', 'Registration not found');
        const { overLimit } = await this.limit.check(ctx);
        const student = await this.students.createInTrx(ctx.trx, ctx.tenantId, p.student);
        await this.limit.flag(ctx, student.id, overLimit);
        if (touchesTerms(p.student)) await auditTerms(ctx, null, student);
        if (reg.consent_version !== null && reg.guardian_name !== null) {
          await this.consent.fromRegistration(ctx.trx, {
            tenantId: ctx.tenantId,
            studentId: student.id,
            version: reg.consent_version,
            guardianName: reg.guardian_name,
            at: new Date(reg.submitted_at as unknown as Date),
            actorId: ctx.actor.sub,
          });
        }
        await ctx.trx.deleteFrom('pending_registrations').where('id', '=', p.id).execute();
        await ctx.audit.record(ctx.trx, {
          tenantId: ctx.tenantId,
          actorType: 'staff',
          actorId: ctx.actor.sub,
          action: 'pending_registration.converted',
          entity: 'pending_registration',
          entityId: p.id,
          data: { studentId: student.id },
        });
        return { entityId: student.id };
      },
    });
  }
}
