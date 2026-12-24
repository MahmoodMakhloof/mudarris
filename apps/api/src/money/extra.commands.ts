import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import { zMonth } from '../common/dates';
import { formatMoney, parseMoney, zCommandAmount } from '../common/money';
import { zUuid } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandHandler, CommandRejection } from '../sync/commands/command.types';
import { InvoiceLedger } from './invoice-ledger.service';
import { assertMoneyMonth, assertStudent, resultOf, staff } from './money.helpers';

const addSchema = z.object({ studentId: zUuid, month: zMonth, title: z.string().trim().min(1).max(60), amount: zCommandAmount }).strict();
const removeSchema = z.object({ id: zUuid }).strict();

/**
 * invoice.add_extra / invoice.remove_extra (edit_invoices): a booklet, a book, a revision class on a student's month, under a name the
 * family reads. The extra is an `invoice_adjustments` row with a title, its id the command's, so a phone shows it before it is sent.
 */
@Injectable()
export class ExtraCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly ledger: InvoiceLedger,
  ) {}

  onModuleInit(): void {
    this.commands.register(this.add);
    this.commands.register(this.remove);
  }

  readonly add: CommandHandler<z.infer<typeof addSchema>> = {
    type: 'invoice.add_extra',
    permission: Permission.EditInvoices,
    schema: addSchema,
    apply: async (ctx, p) => {
      const { trx, tenantId } = ctx;
      await assertStudent(trx, p.studentId);
      await assertMoneyMonth(trx, p.month);
      // A free student, or one billed later in the month, buys the booklet too: the invoice is made when there is none.
      const ensured = await this.ledger.ensureInvoice(trx, tenantId, p.studentId, p.month, 'manual', { allowUnbillable: true, actor: staff(ctx) });
      if (!ensured) throw new CommandRejection('not_billable', 'No invoice could be created for this month');
      const { id } = ensured;
      const read = () => trx.selectFrom('invoices').select(['net', 'adjustments_total', 'status', 'cancel_reason']).where('id', '=', id).forUpdate().executeTakeFirstOrThrow();
      let inv = await read();
      const was = inv.status;
      if (was === 'cancelled') {
        // Cancelled by hand means "nothing for this month": the staff bring it back first, knowing it bills the month again.
        if (inv.cancel_reason === 'manual') throw new CommandRejection('invoice_cancelled', 'The invoice of this month is cancelled');
        await this.ledger.reviveEmpty(trx, tenantId, id);
        inv = await read();
      }
      const amount = parseMoney(p.amount);
      await trx.updateTable('invoices').set({ adjustments_total: formatMoney(parseMoney(inv.adjustments_total) + amount) }).where('id', '=', id).execute();
      await trx
        .insertInto('invoice_adjustments')
        .values({
          id: ctx.commandId,
          tenant_id: tenantId,
          invoice_id: id,
          student_id: p.studentId,
          month: p.month,
          kind: 'manual',
          delta: formatMoney(amount),
          proposed_pricing: null,
          proposed_gross: null,
          proposed_discount: null,
          reason: 'manual',
          note: null,
          title: p.title,
          status: 'confirmed',
          created_by: ctx.actor.sub,
          decided_by: ctx.actor.sub,
          decided_at: sql<Date>`now()`,
        })
        .execute();
      const { before, after } = await this.ledger.recompute(trx, tenantId, id, staff(ctx));
      await ctx.audit.record(trx, {
        tenantId,
        actorType: 'staff',
        actorId: ctx.actor.sub,
        action: 'invoice.extra_added',
        entity: 'invoice',
        entityId: id,
        data: {
          studentId: p.studentId,
          month: p.month,
          extraId: ctx.commandId,
          title: p.title,
          amount: formatMoney(amount),
          before: { ...before, net: inv.net, status: was },
          after,
        },
      });
      return { entityId: id, data: { ...(await resultOf(trx, id)), extraId: ctx.commandId } };
    },
  };

  /** Taking off one that is off already is applied: two phones may do it. What was paid for it becomes the student's credit. */
  readonly remove: CommandHandler<z.infer<typeof removeSchema>> = {
    type: 'invoice.remove_extra',
    permission: Permission.EditInvoices,
    schema: removeSchema,
    apply: async (ctx, p) => {
      const { trx, tenantId } = ctx;
      const x = await trx
        .selectFrom('invoice_adjustments')
        .select(['invoice_id', 'student_id', 'month', 'title', 'delta', 'status'])
        .where('id', '=', p.id)
        .where('title', 'is not', null)
        .executeTakeFirst();
      if (!x) throw new CommandRejection('not_found', 'Extra not found');
      const id = x.invoice_id;
      if (x.status === 'dismissed') return { entityId: id, data: await resultOf(trx, id) };
      const inv = await trx.selectFrom('invoices').select(['net', 'adjustments_total']).where('id', '=', id).forUpdate().executeTakeFirstOrThrow();
      const amount = parseMoney(x.delta);
      // A discount given by hand on top of it: the invoice cannot owe less than nothing.
      if (parseMoney(inv.net) - amount < 0n) throw new CommandRejection('net_would_be_negative', 'Without the extra the invoice net would be negative');
      await trx.updateTable('invoices').set({ adjustments_total: formatMoney(parseMoney(inv.adjustments_total) - amount) }).where('id', '=', id).execute();
      await trx.updateTable('invoice_adjustments').set({ status: 'dismissed', decided_by: ctx.actor.sub, decided_at: sql<Date>`now()` }).where('id', '=', p.id).execute();
      const { before, after } = await this.ledger.recompute(trx, tenantId, id, staff(ctx));
      await ctx.audit.record(trx, {
        tenantId,
        actorType: 'staff',
        actorId: ctx.actor.sub,
        action: 'invoice.extra_removed',
        entity: 'invoice',
        entityId: id,
        data: { studentId: x.student_id, month: x.month, extraId: p.id, title: x.title, amount: formatMoney(amount), before: { ...before, net: inv.net }, after },
      });
      return { entityId: id, data: await resultOf(trx, id) };
    },
  };
}
