import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { z } from 'zod';
import { isValidIsoDate } from '../common/dates';
import { formatMoney, parseMoney, zCommandAmount } from '../common/money';
import { zUuid } from '../common/uuid';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection, type CommandContext, type CommandHandler } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';

export const EXPENSE_CATEGORIES = ['rent', 'staff', 'printing', 'transport', 'other'] as const;

const saveSchema = z
  .object({
    id: zUuid,
    date: z.string().refine(isValidIsoDate, 'must be a real date (YYYY-MM-DD)'),
    category: z.enum(EXPENSE_CATEGORIES),
    amount: zCommandAmount,
    note: z.string().trim().max(200).nullable().optional(),
  })
  .strict();
const deleteSchema = z.object({ id: zUuid }).strict();

type Expense = { id: string; date: string; category: string; amount: string; note: string | null; createdBy: string };

/** expense.save / expense.delete and the `expenses` feed entity (view_reports: what is spent says what is earned). */
@Injectable()
export class ExpenseCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
  ) {}

  onModuleInit(): void {
    this.feed.register({ entity: 'expenses', permission: Permission.ViewReports, load: (trx, ids) => this.load(trx, ids) });
    this.commands.register(this.save);
    this.commands.register(this.remove);
  }

  private async load(trx: Transaction<DB>, ids: string[]): Promise<Map<string, Expense>> {
    const rows = await trx
      .selectFrom('expenses')
      .select(['id', 'category', 'amount', 'note', 'created_by', sql<string>`to_char(date, 'YYYY-MM-DD')`.as('date')])
      .where('id', 'in', ids)
      .execute();
    return new Map(
      rows.map((r) => [r.id, { id: r.id, date: r.date, category: r.category, amount: formatMoney(parseMoney(r.amount)), note: r.note, createdBy: r.created_by }]),
    );
  }

  /** Writes one expense, new or corrected: the whole of it each time, so the last arrival wins. */
  readonly save: CommandHandler<z.infer<typeof saveSchema>> = {
    type: 'expense.save',
    permission: Permission.ViewReports,
    schema: saveSchema,
    apply: async (ctx, p) => {
      const near = await ctx.trx
        .selectFrom('teacher_profiles')
        .select(sql<boolean>`${p.date}::date <= (now() at time zone timezone)::date + 31`.as('ok'))
        .executeTakeFirst();
      if (!near?.ok) throw new CommandRejection('validation_failed', 'date cannot be more than 31 days ahead');
      const before = (await this.load(ctx.trx, [p.id])).get(p.id) ?? null;
      const row = { date: p.date, category: p.category, amount: p.amount, note: p.note || null };
      if (before) await ctx.trx.updateTable('expenses').set(row).where('id', '=', p.id).execute();
      // An id that is another teacher's is a unique violation: `already_exists`.
      else await ctx.trx.insertInto('expenses').values({ id: p.id, tenant_id: ctx.tenantId, created_by: ctx.actor.sub, ...row }).execute();
      await this.audit(ctx, 'expense.saved', p.id, { before, after: (await this.load(ctx.trx, [p.id])).get(p.id) });
      return { entityId: p.id };
    },
  };

  /** Deleting one that is not there is applied: two phones may delete the same one. */
  readonly remove: CommandHandler<z.infer<typeof deleteSchema>> = {
    type: 'expense.delete',
    permission: Permission.ViewReports,
    schema: deleteSchema,
    apply: async (ctx, p) => {
      const before = (await this.load(ctx.trx, [p.id])).get(p.id);
      if (before) {
        await ctx.trx.deleteFrom('expenses').where('id', '=', p.id).execute();
        await this.audit(ctx, 'expense.deleted', p.id, { before });
      }
      return { entityId: p.id };
    },
  };

  private audit(ctx: CommandContext, action: 'expense.saved' | 'expense.deleted', id: string, data: Record<string, unknown>): Promise<unknown> {
    return ctx.audit.record(ctx.trx, { tenantId: ctx.tenantId, actorType: 'staff', actorId: ctx.actor.sub, action, entity: 'expense', entityId: id, data });
  }
}
