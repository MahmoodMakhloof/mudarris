import { Injectable, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { isValidIsoDate } from '../common/dates';
import { canonicalEgyptPhone } from '../common/egypt';
import { zMoney } from '../common/money';
import { zUuid } from '../common/uuid';
import { scheduleItem } from '../groups/group.commands';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection } from '../sync/commands/command.types';
import { StudentLimitGuard } from '../billing/student-limit.guard';
import { auditTerms, touchesTerms } from './student-terms';
import { loadStudentViews } from './student.view';
import { StudentsService } from './students.service';

const uuid = zUuid;
const phone = z
  .string()
  .transform((s, ctx) => {
    const p = canonicalEgyptPhone(s);
    if (!p) ctx.addIssue({ code: 'custom', message: 'must be an Egyptian mobile number' });
    return p as string;
  });
const text = (max: number) => z.string().trim().max(max);
const date = z.string().refine(isValidIsoDate, 'must be a real date (YYYY-MM-DD)');

const fields = {
  name: text(200).min(1),
  phone: phone.nullable(),
  parentName: text(200).nullable(),
  parentPhone: phone.nullable(),
  groupId: uuid.nullable(),
  discountType: z.enum(['none', 'sibling', 'free', 'custom']),
  discountValue: zMoney,
  discountIsPercent: z.boolean(),
  exemptionReason: text(100).nullable(),
  familyId: uuid.nullable(),
  isPrivate: z.boolean(),
  customMonthlyFee: zMoney.nullable(),
  privateSchedule: z.array(scheduleItem).max(14).nullable(),
  notes: text(2000).nullable(),
  joinDate: date,
  status: z.enum(['active', 'inactive', 'suspended']),
};

const CROCKFORD_8 = /^[0-9A-HJKMNP-TV-Z]{8}$/;

const optionalFields = fields;
export const studentCreateSchema = z
  .object({ id: uuid, cardCode: z.string().regex(CROCKFORD_8, 'must be 8 Crockford base32 chars'), name: fields.name })
  .extend({
    phone: optionalFields.phone.optional(),
    parentName: optionalFields.parentName.optional(),
    parentPhone: optionalFields.parentPhone.optional(),
    groupId: optionalFields.groupId.optional(),
    discountType: optionalFields.discountType.optional(),
    discountValue: optionalFields.discountValue.optional(),
    discountIsPercent: optionalFields.discountIsPercent.optional(),
    exemptionReason: optionalFields.exemptionReason.optional(),
    familyId: optionalFields.familyId.optional(),
    isPrivate: optionalFields.isPrivate.optional(),
    customMonthlyFee: optionalFields.customMonthlyFee.optional(),
    privateSchedule: optionalFields.privateSchedule.optional(),
    notes: optionalFields.notes.optional(),
    joinDate: optionalFields.joinDate.optional(),
    status: optionalFields.status.optional(),
  })
  .strict();

const patchSchema = z
  .object({
    id: uuid,
    fields: z
      .object(fields)
      .partial()
      .strict()
      .refine((f) => Object.values(f).some((v) => v !== undefined), 'at least one field is required'),
  })
  .strict();

/** student.create / student.patch (student delete lives in entity.delete). */
@Injectable()
export class StudentCommands implements OnModuleInit {
  constructor(
    private readonly registry: CommandRegistry,
    private readonly students: StudentsService,
    private readonly limit: StudentLimitGuard,
  ) {}

  onModuleInit(): void {
    this.registry.register({
      type: 'student.create',
      permission: Permission.EditStudents,
      schema: studentCreateSchema,
      apply: async (ctx, p) => {
        const exists = await ctx.trx.selectFrom('students').select('id').where('id', '=', p.id).executeTakeFirst();
        if (exists) throw new CommandRejection('already_exists', 'Student already exists');
        const { overLimit } = await this.limit.check(ctx);
        const s = await this.students.createInTrx(ctx.trx, ctx.tenantId, p);
        await this.limit.flag(ctx, s.id, overLimit);
        if (touchesTerms(p)) await auditTerms(ctx, null, s);
        return { entityId: s.id, ...(s.cardCode !== p.cardCode ? { data: { cardCode: s.cardCode } } : {}) };
      },
    });

    this.registry.register({
      type: 'student.patch',
      permission: Permission.EditStudents,
      schema: patchSchema,
      apply: async (ctx, p) => {
        // Setting a student active from inactive/suspended takes a seat, exactly like a create.
        let overLimit = false;
        if (p.fields.status === 'active') {
          const cur = await ctx.trx.selectFrom('students').select(['status', 'deleted_at']).where('id', '=', p.id).executeTakeFirst();
          if (cur && !cur.deleted_at && cur.status !== 'active') overLimit = (await this.limit.check(ctx)).overLimit;
        }
        const [before] = touchesTerms(p.fields) ? await loadStudentViews(ctx.trx, [p.id]) : [];
        const s = await this.students.patch(ctx.trx, ctx.tenantId, p.id, p.fields);
        if (!s) throw new CommandRejection('not_found', 'Student not found');
        await this.limit.flag(ctx, s.id, overLimit);
        if (before) await auditTerms(ctx, before, s);
        return { entityId: s.id };
      },
    });
  }
}
