import { Injectable, Logger, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { zMonth } from '../common/dates';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import type { CommandHandler } from '../sync/commands/command.types';
import { calendarRowId } from './money-ids';
import { assertMoneyMonth, guardMoneyRefresh, staff } from './money.helpers';
import { Repricer } from './repricer';

const setSchema = z.object({ month: zMonth, percent: z.number().int().min(0).max(100) }).strict();

/** billing_calendar.set (manage_settings): a partial (or holiday) month, then that month's invoices are repriced. */
@Injectable()
export class CalendarCommands implements OnModuleInit {
  private readonly logger = new Logger(CalendarCommands.name);

  constructor(
    private readonly commands: CommandRegistry,
    private readonly repricer: Repricer,
  ) {}

  onModuleInit(): void {
    this.commands.register(this.set);
  }

  readonly set: CommandHandler<z.infer<typeof setSchema>> = {
    type: 'billing_calendar.set',
    permission: Permission.ManageSettings,
    schema: setSchema,
    apply: async (ctx, p) => {
      const { trx, tenantId } = ctx;
      await assertMoneyMonth(trx, p.month);
      const id = calendarRowId(p.month);
      const cur = await trx.selectFrom('billing_calendar').select('percent').where('month', '=', p.month).forUpdate().executeTakeFirst();
      const before = cur ? cur.percent : 100;

      // A full month has no row: 100 deletes it (feed tombstone). Unchanged writes nothing (no seq).
      if (p.percent === 100) {
        if (cur) await trx.deleteFrom('billing_calendar').where('month', '=', p.month).execute();
      } else if (!cur) {
        await trx.insertInto('billing_calendar').values({ tenant_id: tenantId, month: p.month, id, percent: p.percent }).execute();
      } else if (cur.percent !== p.percent) {
        await trx.updateTable('billing_calendar').set({ percent: p.percent }).where('month', '=', p.month).execute();
      }
      if (before !== p.percent) {
        await ctx.audit.record(trx, {
          tenantId,
          actorType: 'staff',
          actorId: ctx.actor.sub,
          action: 'billing_calendar.changed',
          entity: 'billing_calendar',
          entityId: id,
          data: { month: p.month, before: { percent: before }, after: { percent: p.percent } },
        });
      }

      // M3: the calendar row is a setting; a money rejection while repricing the month never vetoes it.
      const refresh = await guardMoneyRefresh(ctx, this.logger, { trigger: 'billing_calendar.set', entity: 'billing_calendar', entityId: id, data: { month: p.month } }, () =>
        this.repricer.repriceMonth(trx, tenantId, p.month, 'calendar_changed', staff(ctx)),
      );
      const r = refresh.skipped ? null : refresh.value;
      return {
        entityId: id,
        data: {
          percent: p.percent,
          repriced: r?.repriced.length ?? 0,
          proposed: r?.proposed.length ?? 0,
          cancelled: r?.cancelled.length ?? 0,
          restored: r?.restored.length ?? 0,
          refreshSkipped: refresh.skipped,
        },
      };
    },
  };
}
