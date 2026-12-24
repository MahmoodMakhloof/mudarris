import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { z } from 'zod';
import { isValidIsoDate } from '../common/dates';
import { zUuid } from '../common/uuid';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection, type CommandContext } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';
import { loadClassDays } from './class-days';
import { classDayId } from './session-ids';

const day = z.string().refine(isValidIsoDate, 'must be a real date (YYYY-MM-DD)');
/** Trimmed; an empty text is none. */
const text = (max: number) =>
  z
    .string()
    .trim()
    .max(max)
    .nullable()
    .transform((v) => v || null)
    .optional();

const logSchema = z
  .object({ groupId: zUuid, date: day, topic: text(200), homework: text(1000) })
  .strict()
  .refine((p) => p.topic !== undefined || p.homework !== undefined, 'topic or homework is required');

const planSchema = z
  .object({
    groupId: zUuid,
    date: day,
    plan: z.enum(['cancelled', 'moved', 'extra']).nullable(),
    newDate: day.optional(),
    newTime: z
      .string()
      .regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'must be HH:MM (24h)')
      .optional(),
    durationMinutes: z.number().int().min(15).max(480).optional(),
    note: text(300),
  })
  .strict()
  .superRefine((p, ctx) => {
    const issue = (path: string, message: string) => ctx.addIssue({ code: 'custom', path: [path], message });
    const timed = p.plan === 'moved' || p.plan === 'extra';
    if (timed !== (p.newTime !== undefined)) issue('newTime', timed ? 'is required' : `is not for ${p.plan ?? 'no change'}`);
    if ((p.plan === 'moved') !== (p.newDate !== undefined)) issue('newDate', p.plan === 'moved' ? 'is required' : 'is only for moved');
    if (!timed && p.durationMinutes !== undefined) issue('durationMinutes', 'is only for moved and extra');
    if (p.plan === null && p.note) issue('note', 'is only for a change');
  });

type LogPayload = z.infer<typeof logSchema>;
type PlanPayload = z.infer<typeof planSchema>;
type Fields = {
  topic: string | null;
  homework: string | null;
  plan: 'cancelled' | 'moved' | 'extra' | null;
  new_date: string | null;
  new_time: string | null;
  duration_minutes: number | null;
  plan_note: string | null;
};

/** How far ahead a class can be cancelled, moved or added. */
const PLAN_DAYS = 366;

/**
 * class.log (what was taught and the homework in words) and class.plan (cancelled, moved, or one more), with the `class_days` feed entity.
 * One row per (group, date), kept only while it says something. Each command writes its own fields: whoever writes the homework never
 * undoes a change of the time.
 */
@Injectable()
export class ClassCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
  ) {}

  onModuleInit(): void {
    this.feed.register({ entity: 'class_days', permission: Permission.ViewGroups, load: (trx, ids) => loadClassDays(trx, ids) });

    this.commands.register<LogPayload>({
      type: 'class.log',
      permission: Permission.MarkHomework,
      schema: logSchema as z.ZodType<LogPayload>,
      apply: (ctx, p) =>
        this.write(ctx, p.groupId, p.date, 1, {
          ...(p.topic !== undefined ? { topic: p.topic } : {}),
          ...(p.homework !== undefined ? { homework: p.homework } : {}),
        }),
    });

    this.commands.register<PlanPayload>({
      type: 'class.plan',
      permission: Permission.EditGroups,
      schema: planSchema as z.ZodType<PlanPayload>,
      apply: async (ctx, p) => {
        if (p.newDate !== undefined) await this.checkDay(ctx.trx, p.newDate, PLAN_DAYS);
        return this.write(ctx, p.groupId, p.date, PLAN_DAYS, {
          plan: p.plan,
          new_date: p.newDate ?? null,
          new_time: p.newTime ?? null,
          duration_minutes: p.durationMinutes ?? null,
          plan_note: p.note ?? null,
        });
      },
    });
  }

  private async write(ctx: CommandContext, groupId: string, date: string, daysAhead: number, change: Partial<Fields>): Promise<{ entityId: string }> {
    const { trx } = ctx;
    const group = await trx.selectFrom('groups').select('id').where('id', '=', groupId).executeTakeFirst();
    if (!group) throw new CommandRejection('not_found', 'Group not found');
    await this.checkDay(trx, date, daysAhead);

    const id = classDayId(groupId, date);
    const old = await trx
      .selectFrom('class_days')
      .select(['topic', 'homework', 'plan', 'new_time', 'duration_minutes', 'plan_note', sql<string | null>`to_char(new_date, 'YYYY-MM-DD')`.as('new_date')])
      .where('group_id', '=', groupId)
      .where('date', '=', date)
      .executeTakeFirst();
    const empty: Fields = { topic: null, homework: null, plan: null, new_date: null, new_time: null, duration_minutes: null, plan_note: null };
    const row: Fields = { ...empty, ...old, ...change };
    if (row.topic === null && row.homework === null && row.plan === null) {
      if (old) await trx.deleteFrom('class_days').where('group_id', '=', groupId).where('date', '=', date).execute();
      return { entityId: id };
    }
    await trx
      .insertInto('class_days')
      .values({ id, tenant_id: ctx.tenantId, group_id: groupId, date, updated_by: ctx.actor.sub, ...row })
      .onConflict((oc) => oc.columns(['tenant_id', 'group_id', 'date']).doUpdateSet({ ...row, updated_by: ctx.actor.sub }))
      .execute();
    return { entityId: id };
  }

  /** At most `ahead` days after today in the tenant's zone. */
  private async checkDay(trx: Transaction<DB>, date: string, ahead: number): Promise<void> {
    const r = await trx
      .selectFrom('teacher_profiles')
      .select(sql<boolean>`${date}::date <= (now() at time zone timezone)::date + ${ahead}::int`.as('ok'))
      .executeTakeFirst();
    if (!r) throw new CommandRejection('validation_failed', 'teacher profile is missing');
    if (!r.ok) throw new CommandRejection('validation_failed', `date cannot be more than ${ahead === 1 ? 'one day' : `${ahead} days`} ahead`);
  }
}
