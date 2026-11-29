import { Injectable, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { canonicalEgyptPhone } from '../common/egypt';
import { UUID_RE } from '../common/uuid';
import { scheduleItem } from '../groups/group.commands';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection } from '../sync/commands/command.types';
import { StudentsService } from './students.service';

const uuid = z.string().regex(UUID_RE, 'must be a uuid');
const money = z.string().regex(/^\d{1,10}(\.\d{1,2})?$/, 'must be a decimal string like "250.00"');
const phone = z
  .string()
  .transform((s, ctx) => {
    const p = canonicalEgyptPhone(s);
    if (!p) ctx.addIssue({ code: 'custom', message: 'must be an Egyptian mobile number' });
    return p as string;
  });
const text = (max: number) => z.string().trim().max(max);
const date = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).refine((s) => new Date(`${s}T00:00:00Z`).toISOString().startsWith(s), 'must be a real date');

const fields = {
  name: text(200).min(1),
  phone: phone.nullable(),
  parentName: text(200).nullable(),
  parentPhone: phone.nullable(),
  groupId: uuid.nullable(),
  discountType: z.enum(['none', 'sibling', 'free', 'custom']),
  discountValue: money,
  discountIsPercent: z.boolean(),
  exemptionReason: text(100).nullable(),
  familyId: uuid.nullable(),
  isPrivate: z.boolean(),
  customMonthlyFee: money.nullable(),
  privateSchedule: z.array(scheduleItem).max(14).nullable(),
  notes: text(2000).nullable(),
  joinDate: date,
  status: z.enum(['active', 'inactive', 'suspended']),
};

const CROCKFORD_8 = /^[0-9A-HJKMNP-TV-Z]{8}$/;

const optionalFields = fields;
const createSchema = z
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
  ) {}

  onModuleInit(): void {
    this.registry.register({
      type: 'student.create',
      permission: Permission.EditStudents,
      schema: createSchema,
      apply: async (ctx, p) => {
        const exists = await ctx.trx.selectFrom('students').select('id').where('id', '=', p.id).executeTakeFirst();
        if (exists) throw new CommandRejection('already_exists', 'Student already exists');
        const s = await this.students.createInTrx(ctx.trx, ctx.tenantId, p);
        return { entityId: s.id, ...(s.cardCode !== p.cardCode ? { data: { cardCode: s.cardCode } } : {}) };
      },
    });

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
