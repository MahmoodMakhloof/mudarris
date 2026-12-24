import { Injectable, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { canonicalJson } from '../common/canonical-json';
import { GRADES, STAGES } from '../common/egypt';
import { zMoney } from '../common/money';
import { zUuid } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';
import { PlanLimitError, PlanLimitsService } from '../billing/plan-limits.service';
import { GroupsService } from './groups.service';

const uuid = zUuid;

export const scheduleItem = z
  .object({
    day: z.enum(['saturday', 'sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday']),
    time: z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'must be HH:MM (24h)'),
    durationMinutes: z.number().int().min(15).max(480),
    location: z.string().trim().max(100).optional(),
  })
  .strict();

const fields = {
  name: z.string().trim().min(1).max(200),
  subject: z.string().trim().min(1).max(100),
  stage: z.enum(STAGES),
  gradeYear: z.enum(GRADES),
  schedule: z.array(scheduleItem).max(14),
  maxStudents: z.number().int().min(1).max(10000).nullable(),
  billingMode: z.enum(['monthly', 'per_session']),
  pricePerMonth: zMoney,
  pricePerSession: zMoney,
  sessionsPerPayment: z.number().int().min(1).max(60),
  chargeAbsence: z.boolean(),
  isOnline: z.boolean(),
  color: z.string().regex(/^#[0-9A-F]{6}$/, 'must be #RRGGBB (uppercase)').nullable(),
  sortOrder: z.number().int().min(0).max(100000),
};

const gradeMatchesStage = (grade: string, stage: string) => grade.endsWith(`_${stage}`);

const createSchema = z
  .object({ id: uuid, name: fields.name, subject: fields.subject, stage: fields.stage, gradeYear: fields.gradeYear })
  .extend({
    schedule: fields.schedule.optional(),
    maxStudents: fields.maxStudents.optional(),
    billingMode: fields.billingMode.optional(),
    pricePerMonth: fields.pricePerMonth.optional(),
    pricePerSession: fields.pricePerSession.optional(),
    sessionsPerPayment: fields.sessionsPerPayment.optional(),
    chargeAbsence: fields.chargeAbsence.optional(),
    isOnline: fields.isOnline.optional(),
    color: fields.color.optional(),
    sortOrder: fields.sortOrder.optional(),
  })
  .strict()
  .refine((p) => gradeMatchesStage(p.gradeYear, p.stage), { message: 'gradeYear does not belong to stage', path: ['gradeYear'] });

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

const COLUMNS = {
  name: 'name',
  subject: 'subject',
  stage: 'stage',
  gradeYear: 'grade_year',
  schedule: 'schedule',
  maxStudents: 'max_students',
  billingMode: 'billing_mode',
  pricePerMonth: 'price_per_month',
  pricePerSession: 'price_per_session',
  sessionsPerPayment: 'sessions_per_payment',
  chargeAbsence: 'charge_absence',
  isOnline: 'is_online',
  color: 'color',
  sortOrder: 'sort_order',
} as const;

/** What a group's students pay. */
const TERMS = ['billing_mode', 'price_per_month', 'price_per_session', 'charge_absence'] as const;
const termsOf = (g: { billing_mode: string; price_per_month: string | null; price_per_session: string | null; charge_absence: boolean }) => ({
  billingMode: g.billing_mode,
  pricePerMonth: g.price_per_month,
  pricePerSession: g.price_per_session,
  chargeAbsence: g.charge_absence,
});

/** group.create / group.patch + the `groups` feed entity. (group delete lives in entity.delete.) */
@Injectable()
export class GroupCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
    private readonly groups: GroupsService,
    private readonly limits: PlanLimitsService,
  ) {}

  onModuleInit(): void {
    this.feed.register({ entity: 'groups', permission: Permission.ViewGroups, load: (trx, ids) => this.groups.load(trx, ids) });

    this.commands.register({
      type: 'group.create',
      permission: Permission.EditGroups,
      schema: createSchema,
      apply: async (ctx, p) => {
        const exists = await ctx.trx.selectFrom('groups').select('id').where('id', '=', p.id).executeTakeFirst();
        if (exists) throw new CommandRejection('already_exists', 'Group already exists');
        // Groups are never counted against a plan; only a suspended subscription refuses creation.
        await this.limits.assertCanCreate(ctx.trx, ctx.tenantId, 'group').catch((e: unknown) => {
          throw e instanceof PlanLimitError ? e.toRejection() : e;
        });
        await ctx.trx
          .insertInto('groups')
          .values({
            id: p.id,
            tenant_id: ctx.tenantId,
            name: p.name,
            subject: p.subject,
            stage: p.stage,
            grade_year: p.gradeYear,
            color: p.color ?? null,
            ...(p.schedule !== undefined ? { schedule: JSON.stringify(p.schedule) as never } : {}),
            ...(p.maxStudents !== undefined ? { max_students: p.maxStudents } : {}),
            ...(p.billingMode !== undefined ? { billing_mode: p.billingMode } : {}),
            ...(p.pricePerMonth !== undefined ? { price_per_month: p.pricePerMonth } : {}),
            ...(p.pricePerSession !== undefined ? { price_per_session: p.pricePerSession } : {}),
            ...(p.sessionsPerPayment !== undefined ? { sessions_per_payment: p.sessionsPerPayment } : {}),
            ...(p.chargeAbsence !== undefined ? { charge_absence: p.chargeAbsence } : {}),
            ...(p.isOnline !== undefined ? { is_online: p.isOnline } : {}),
            ...(p.sortOrder !== undefined ? { sort_order: p.sortOrder } : {}),
          })
          .execute();
        return { entityId: p.id };
      },
    });

    this.commands.register({
      type: 'group.patch',
      permission: Permission.EditGroups,
      schema: patchSchema,
      apply: async (ctx, p) => {
        const cur = await ctx.trx
          .selectFrom('groups')
          .select(['id', 'stage', 'grade_year', 'status', ...TERMS])
          .where('id', '=', p.id)
          .executeTakeFirst();
        if (!cur) throw new CommandRejection('not_found', 'Group not found');
        if (cur.status === 'deleted') throw new CommandRejection('entity_deleted', 'Group was deleted');
        const f = p.fields;
        if (!gradeMatchesStage(f.gradeYear ?? cur.grade_year, f.stage ?? cur.stage)) {
          throw new CommandRejection('validation_failed', 'gradeYear does not belong to stage');
        }
        const set: Record<string, unknown> = {};
        for (const [key, col] of Object.entries(COLUMNS)) {
          const v = f[key as keyof typeof f];
          if (v === undefined) continue;
          set[col] = col === 'schedule' ? JSON.stringify(v) : v;
        }
        await ctx.trx.updateTable('groups').set(set).where('id', '=', p.id).execute();
        if (TERMS.some((c) => c in set)) {
          const next = await ctx.trx.selectFrom('groups').select(TERMS).where('id', '=', p.id).executeTakeFirstOrThrow();
          const before = termsOf(cur), after = termsOf(next);
          if (canonicalJson(before) !== canonicalJson(after)) {
            await ctx.audit.record(ctx.trx, {
              tenantId: ctx.tenantId,
              actorType: 'staff',
              actorId: ctx.actor.sub,
              action: 'group.terms_changed',
              entity: 'group',
              entityId: p.id,
              data: { before, after },
            });
          }
        }
        return { entityId: p.id };
      },
    });
  }
}
