import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import { zMonth } from '../common/dates';
import { newId } from '../common/ids';
import { formatMoney, parseMoney, zCommandDelta } from '../common/money';
import { zUuid } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandContext, type CommandHandler, CommandRejection } from '../sync/commands/command.types';
import { InvoiceLedger } from './invoice-ledger.service';
import { invoiceId } from './money-ids';
import { assertMoneyMonth, assertStudent, resultOf, staff } from './money.helpers';

const keySchema = z.object({ studentId: zUuid, month: zMonth });

const createSchema = keySchema.strict();
const cancelSchema = keySchema.extend({ reason: z.string().trim().max(200).optional() }).strict();
const uncancelSchema = keySchema.strict();
const adjustSchema = keySchema.extend({ delta: zCommandDelta, reason: z.string().trim().min(1).max(200) }).strict();

type Key = z.infer<typeof keySchema>;

/** invoice.create / cancel / uncancel / adjust (all edit_invoices), addressed by (studentId, month). */
@Injectable()
export class InvoiceCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly ledger: InvoiceLedger,
  ) {}

  onModuleInit(): void {
    for (const h of [this.create, this.cancel, this.uncancel, this.adjust]) this.commands.register(h as CommandHandler);
  }

  /** Validates the key and loads the existing invoice (not_found when there is none). */
  private async existing(ctx: CommandContext, p: Key) {
    await assertStudent(ctx.trx, p.studentId);
    await assertMoneyMonth(ctx.trx, p.month);
    const id = invoiceId(p.studentId, p.month);
    const inv = await ctx.trx.selectFrom('invoices').select(['id', 'collected', 'status', 'cancel_reason', 'adjustments_total', 'net']).where('id', '=', id).forUpdate().executeTakeFirst();
    if (!inv) throw new CommandRejection('not_found', 'Invoice not found');
    return inv;
  }

  private async audit(ctx: CommandContext, action: 'invoice.cancelled' | 'invoice.uncancelled' | 'invoice.adjusted', id: string, data: object) {
    await ctx.audit.record(ctx.trx, { tenantId: ctx.tenantId, actorType: 'staff', actorId: ctx.actor.sub, action, entity: 'invoice', entityId: id, data });
  }

  readonly create: CommandHandler<z.infer<typeof createSchema>> = {
    type: 'invoice.create',
    permission: Permission.EditInvoices,
    schema: createSchema,
    apply: async (ctx, p) => {
      await assertStudent(ctx.trx, p.studentId);
      await assertMoneyMonth(ctx.trx, p.month);
      const ensured = await this.ledger.ensureInvoice(ctx.trx, ctx.tenantId, p.studentId, p.month, 'manual', { actor: staff(ctx) });
      if (!ensured) throw new CommandRejection('not_billable', 'This student is not billable for this month');
      return { entityId: ensured.id, data: await resultOf(ctx.trx, ensured.id) };
    },
  };

  readonly cancel: CommandHandler<z.infer<typeof cancelSchema>> = {
    type: 'invoice.cancel',
    permission: Permission.EditInvoices,
    schema: cancelSchema,
    apply: async (ctx, p) => {
      const inv = await this.existing(ctx, p);
      if (inv.status === 'cancelled') return { entityId: inv.id, data: await resultOf(ctx.trx, inv.id) };
      if (parseMoney(inv.collected) > 0n) throw new CommandRejection('invoice_has_payments', 'Reopen the invoice before cancelling it');
      // status moves with cancelled_at (CHECK); recompute then derives the rest.
      await ctx.trx
        .updateTable('invoices')
        .set({ cancelled_at: new Date(), cancel_reason: 'manual', status: 'cancelled' })
        .where('id', '=', inv.id)
        .execute();
      // A cancelled invoice has no open repricing proposal.
      await ctx.trx
        .updateTable('invoice_adjustments')
        .set({ status: 'superseded', decided_by: ctx.actor.sub, decided_at: sql<Date>`now()` })
        .where('invoice_id', '=', inv.id)
        .where('status', '=', 'proposed')
        .execute();
      const { before, after } = await this.ledger.recompute(ctx.trx, ctx.tenantId, inv.id, staff(ctx));
      await this.audit(ctx, 'invoice.cancelled', inv.id, { studentId: p.studentId, month: p.month, reason: p.reason ?? null, before: { ...before, status: inv.status }, after });
      return { entityId: inv.id, data: await resultOf(ctx.trx, inv.id) };
    },
  };

  readonly uncancel: CommandHandler<z.infer<typeof uncancelSchema>> = {
    type: 'invoice.uncancel',
    permission: Permission.EditInvoices,
    schema: uncancelSchema,
    apply: async (ctx, p) => {
      const inv = await this.existing(ctx, p);
      if (inv.status !== 'cancelled') return { entityId: inv.id, data: await resultOf(ctx.trx, inv.id) };
      await ctx.trx.updateTable('invoices').set({ cancelled_at: null, cancel_reason: null, status: 'pending' }).where('id', '=', inv.id).execute();
      const { after } = await this.ledger.recompute(ctx.trx, ctx.tenantId, inv.id, staff(ctx));
      await this.audit(ctx, 'invoice.uncancelled', inv.id, {
        studentId: p.studentId,
        month: p.month,
        cancelReason: inv.cancel_reason,
        before: { ...after, status: 'cancelled' },
        after,
      });
      return { entityId: inv.id, data: await resultOf(ctx.trx, inv.id) };
    },
  };

  readonly adjust: CommandHandler<z.infer<typeof adjustSchema>> = {
    type: 'invoice.adjust',
    permission: Permission.EditInvoices,
    schema: adjustSchema,
    apply: async (ctx, p) => {
      const inv = await this.existing(ctx, p);
      const delta = parseMoney(p.delta);
      if (parseMoney(inv.net) + delta < 0n) throw new CommandRejection('net_would_be_negative', 'The adjustment would make the invoice net negative');
      await ctx.trx
        .updateTable('invoices')
        .set({ adjustments_total: formatMoney(parseMoney(inv.adjustments_total) + delta) })
        .where('id', '=', inv.id)
        .execute();
      // The adjustment's record (feed entity invoice_adjustments); the amount itself lives in adjustments_total.
      await ctx.trx
        .insertInto('invoice_adjustments')
        .values({
          id: newId(),
          tenant_id: ctx.tenantId,
          invoice_id: inv.id,
          student_id: p.studentId,
          month: p.month,
          kind: 'manual',
          delta: formatMoney(delta),
          proposed_pricing: null,
          proposed_gross: null,
          proposed_discount: null,
          reason: 'manual',
          note: p.reason,
          status: 'confirmed',
          created_by: ctx.actor.sub,
          decided_by: ctx.actor.sub,
          decided_at: sql<Date>`now()`,
        })
        .execute();
      const { before, after } = await this.ledger.recompute(ctx.trx, ctx.tenantId, inv.id, staff(ctx));
      const net = await ctx.trx.selectFrom('invoices').select('net').where('id', '=', inv.id).executeTakeFirstOrThrow();
      await this.audit(ctx, 'invoice.adjusted', inv.id, {
        studentId: p.studentId,
        month: p.month,
        delta: formatMoney(delta),
        reason: p.reason,
        before: { ...before, net: inv.net },
        after: { ...after, net: net.net },
      });
      return { entityId: inv.id, data: await resultOf(ctx.trx, inv.id) };
    },
  };
}
