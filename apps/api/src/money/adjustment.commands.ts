import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import { parseMoney } from '../common/money';
import { zUuid } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandContext, type CommandHandler, CommandRejection } from '../sync/commands/command.types';
import { InvoiceLedger, moneyOf } from './invoice-ledger.service';
import { resultOf, staff } from './money.helpers';
import { computeInvoiceAmount, type PricingInputs } from './pricing';

const idSchema = z.object({ id: zUuid }).strict();

/** invoice_adjustment.confirm / dismiss (edit_invoices): decide an open repricing proposal. */
@Injectable()
export class AdjustmentCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly ledger: InvoiceLedger,
  ) {}

  onModuleInit(): void {
    this.commands.register(this.confirm);
    this.commands.register(this.dismiss);
  }

  /** The adjustment, locked; only an open proposal may be decided. */
  private async open(ctx: CommandContext, id: string) {
    const adj = await ctx.trx
      .selectFrom('invoice_adjustments')
      .select(['id', 'invoice_id', 'student_id', 'month', 'status', 'delta', 'proposed_pricing', 'proposed_gross', 'proposed_discount'])
      .where('id', '=', id)
      .forUpdate()
      .executeTakeFirst();
    if (!adj) throw new CommandRejection('not_found', 'Adjustment not found');
    if (adj.status !== 'proposed') throw new CommandRejection('adjustment_not_open', 'This adjustment is no longer open');
    return adj;
  }

  private async decide(ctx: CommandContext, id: string, status: 'confirmed' | 'dismissed'): Promise<void> {
    await ctx.trx.updateTable('invoice_adjustments').set({ status, decided_by: ctx.actor.sub, decided_at: sql<Date>`now()` }).where('id', '=', id).execute();
  }

  readonly confirm: CommandHandler<z.infer<typeof idSchema>> = {
    type: 'invoice_adjustment.confirm',
    permission: Permission.EditInvoices,
    schema: idSchema,
    apply: async (ctx, p) => {
      const adj = await this.open(ctx, p.id);
      const { trx, tenantId } = ctx;
      const inv = await trx
        .selectFrom('invoices')
        .select(['gross', 'discount', 'adjustments_total', 'net', 'collected', 'status'])
        .where('id', '=', adj.invoice_id)
        .forUpdate()
        .executeTakeFirstOrThrow();
      // invoice.cancel supersedes open proposals; this is the defensive backstop.
      if (inv.status === 'cancelled') throw new CommandRejection('adjustment_not_open', 'The invoice is cancelled');
      // An open proposal is always kind 'rules', so it carries all proposed_* (CHECK).
      const pricing = adj.proposed_pricing as PricingInputs;
      // Carried from Task 7 review: a per-session proposal is priced at confirm time from the
      // current session count, so gross == unitPrice x session_count always holds (attendance
      // refreshes open proposals, but a count can still move under one, e.g. an import).
      let count: number | null = null;
      let amount = { gross: adj.proposed_gross as string, discount: adj.proposed_discount as string };
      if (pricing.mode === 'per_session') {
        count = await this.ledger.sessionCount(trx, adj.student_id, adj.month, pricing.absences);
        amount = computeInvoiceAmount(pricing, count);
      }
      const resulting = parseMoney(amount.gross) - parseMoney(amount.discount) + parseMoney(inv.adjustments_total);
      if (resulting < 0n) {
        throw new CommandRejection('net_would_be_negative', 'Confirming would make the invoice net negative with its manual adjustments');
      }
      await trx
        .updateTable('invoices')
        .set({
          pricing: JSON.stringify(pricing),
          gross: amount.gross,
          discount: amount.discount,
          mode: pricing.mode,
          group_id: pricing.groupId,
          session_count: count,
        })
        .where('id', '=', adj.invoice_id)
        .execute();
      await this.decide(ctx, adj.id, 'confirmed');
      const { after } = await this.ledger.recompute(trx, tenantId, adj.invoice_id, staff(ctx));
      await ctx.audit.record(trx, {
        tenantId,
        actorType: 'staff',
        actorId: ctx.actor.sub,
        action: 'adjustment.confirmed',
        entity: 'invoice',
        entityId: adj.invoice_id,
        data: {
          adjustmentId: adj.id,
          studentId: adj.student_id,
          month: adj.month,
          delta: adj.delta,
          proposedGross: adj.proposed_gross,
          appliedGross: amount.gross,
          sessionCount: count,
          before: moneyOf(inv),
          after,
        },
      });
      return { entityId: adj.id, data: { invoiceId: adj.invoice_id, ...(await resultOf(trx, adj.invoice_id)) } };
    },
  };

  readonly dismiss: CommandHandler<z.infer<typeof idSchema>> = {
    type: 'invoice_adjustment.dismiss',
    permission: Permission.EditInvoices,
    schema: idSchema,
    apply: async (ctx, p) => {
      const adj = await this.open(ctx, p.id);
      await this.decide(ctx, adj.id, 'dismissed');
      await ctx.audit.record(ctx.trx, {
        tenantId: ctx.tenantId,
        actorType: 'staff',
        actorId: ctx.actor.sub,
        action: 'adjustment.dismissed',
        entity: 'invoice',
        entityId: adj.invoice_id,
        data: { adjustmentId: adj.id, studentId: adj.student_id, month: adj.month, delta: adj.delta, proposedGross: adj.proposed_gross, proposedDiscount: adj.proposed_discount },
      });
      return { entityId: adj.id, data: { invoiceId: adj.invoice_id, ...(await resultOf(ctx.trx, adj.invoice_id)) } };
    },
  };
}
