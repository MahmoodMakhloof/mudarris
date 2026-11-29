import { z } from 'zod';
import { sql, Transaction } from 'kysely';
import { isValidIsoDate } from '../common/dates';
import { zUuid } from '../common/uuid';
import type { DB } from '../db/schema';
import type { Permission } from '../permissions/permission.enum';
import type { CommandHandler } from '../sync/commands/command.types';
import { CommandRejection } from '../sync/commands/command.types';
import type { FeedEntity } from '../sync/feed.registry';
import { sessionRowId } from './session-ids';

const uuid = zUuid;
const date = z.string().refine(isValidIsoDate, 'must be a real date (YYYY-MM-DD)');
const key = { studentId: uuid, groupId: uuid, date };

type Kind = 'attendance' | 'homework';

/** Builds the mark/clear handlers and feed entity shared by attendance and homework. */
export function sessionHandlers(opts: {
  kind: Kind;
  statuses: readonly [string, ...string[]];
  markPermission: Permission;
  viewPermission: Permission;
}): { feed: FeedEntity; mark: CommandHandler; clear: CommandHandler } {
  const { kind } = opts;
  const markSchema = z.object({ ...key, status: z.enum(opts.statuses), notes: z.string().trim().max(1000).nullable().optional() }).strict();
  const clearSchema = z.object(key).strict();

  /** Date must be <= tomorrow in the tenant's timezone; student and group must exist (RLS-scoped). */
  async function check(trx: Transaction<DB>, studentId: string, groupId: string, day: string): Promise<void> {
    const student = await trx.selectFrom('students').select('id').where('id', '=', studentId).executeTakeFirst();
    const group = await trx.selectFrom('groups').select('id').where('id', '=', groupId).executeTakeFirst();
    if (!student || !group) throw new CommandRejection('not_found', 'Student or group not found');
    const ok = await trx
      .selectFrom('teacher_profiles')
      .select(sql<boolean>`${day}::date <= (now() at time zone timezone)::date + 1`.as('ok'))
      .executeTakeFirst();
    if (!ok) throw new CommandRejection('validation_failed', 'teacher profile is missing');
    if (!ok.ok) throw new CommandRejection('validation_failed', 'date cannot be more than one day ahead');
  }

  const feed: FeedEntity = {
    entity: kind,
    permission: opts.viewPermission,
    load: async (trx, ids) => {
      const rows = await trx
        .selectFrom(kind)
        .select(['id', 'student_id', 'group_id', 'status', 'marked_by', 'notes', sql<string>`to_char(date, 'YYYY-MM-DD')`.as('date')])
        .where('id', 'in', ids)
        .execute();
      return new Map(
        rows.map((r) => [
          r.id,
          { id: r.id, studentId: r.student_id, groupId: r.group_id, date: r.date, status: r.status, notes: r.notes, markedBy: r.marked_by },
        ]),
      );
    },
  };

  const mark: CommandHandler<z.infer<typeof markSchema>> = {
    type: `${kind}.mark`,
    permission: opts.markPermission,
    schema: markSchema,
    apply: async (ctx, p) => {
      await check(ctx.trx, p.studentId, p.groupId, p.date);
      const id = sessionRowId(kind, p.studentId, p.groupId, p.date);
      const notes = p.notes || null;
      await ctx.trx
        .insertInto(kind)
        .values({ id, tenant_id: ctx.tenantId, student_id: p.studentId, group_id: p.groupId, date: p.date, status: p.status as never, marked_by: ctx.actor.sub, notes })
        .onConflict((oc) =>
          oc.columns(['tenant_id', 'student_id', 'group_id', 'date']).doUpdateSet({ status: p.status as never, notes, marked_by: ctx.actor.sub }),
        )
        .execute();
      return { entityId: id };
    },
  };

  const clear: CommandHandler<z.infer<typeof clearSchema>> = {
    type: `${kind}.clear`,
    permission: opts.markPermission,
    schema: clearSchema,
    apply: async (ctx, p) => {
      await check(ctx.trx, p.studentId, p.groupId, p.date);
      await ctx.trx.deleteFrom(kind).where('student_id', '=', p.studentId).where('group_id', '=', p.groupId).where('date', '=', p.date).execute();
      return { entityId: sessionRowId(kind, p.studentId, p.groupId, p.date) };
    },
  };

  return { feed, mark, clear: clear as CommandHandler };
}
