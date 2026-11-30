import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import { zMonth } from '../common/dates';
import { formatMoney, parseMoney, zPositiveMoney } from '../common/money';
import { zUuid } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandContext, type CommandHandler, CommandRejection } from '../sync/commands/command.types';
import { type InvoiceMoney, InvoiceLedger, moneyOf } from './invoice-ledger.service';
import { unseenVoided } from './ledger';
import { assertMoneyMonth, assertStudent, resultOf, staff } from './money.helpers';
import { effectiveTs } from './payment.commands';

const applySchema = z.object({ studentId: zUuid, month: zMonth, amount: zPositiveMoney }).strict();

const refundSchema = z
  .object({
    studentId: zUuid,
    amount: zPositiveMoney,
    note: z
      .string()
      .trim()
      .max(500)
      .optional()
      .transform((s) => s || null),
  })
  .strict();

const resolveSchema = z.object({ id: zUuid, action: z.enum(['acknowledge', 'restore_payment']) }).strict();

/** The student's stored credit balance (0 when the student never had one). */
async function balanceOf(ctx: CommandContext, studentId: string): Promise<bigint> {
  const row = await ctx.trx.selectFrom('student_credits').select('balance').where('student_id', '=', studentId).executeTakeFirst();
  return row ? parseMoney(row.balance) : 0n;
}

/**
 * credit.apply / credit.refund / money_conflict.resolve (all edit_invoices). Credit is never
 * applied automatically: it is spent only by an explicit credit.apply. Every change is an
 * appended payment event; balances and conflicts are re-derived (R7) from the event set.
 */
@Injectable()
export class CreditCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly ledger: InvoiceLedger,
  ) {}

  onModuleInit(): void {
    for (const h of [this.apply, this.refund, this.resolve]) this.commands.register(h as CommandHandler);
  }

  readonly apply: CommandHandler<z.infer<typeof applySchema>> = {
    type: 'credit.apply',
    permission: Permission.EditInvoices,
    schema: applySchema,
    apply: async (ctx, p) => {
      const { trx, tenantId } = ctx;
      await assertStudent(trx, p.studentId);
      await assertMoneyMonth(trx, p.month);
      const ensured = await this.ledger.ensureInvoice(trx, tenantId, p.studentId, p.month, 'manual', { actor: staff(ctx) });
      if (!ensured) throw new CommandRejection('not_billable', 'This student is not billable for this month');
      const id = ensured.id;

      const amount = parseMoney(p.amount);
      const balanceBefore = await balanceOf(ctx, p.studentId);
      if (amount > balanceBefore) throw new CommandRejection('insufficient_credit', `The student's credit is ${formatMoney(balanceBefore)}`);
      const { remaining } = await resultOf(trx, id);
      if (amount > parseMoney(remaining)) throw new CommandRejection('exceeds_remaining', `The invoice has ${remaining} remaining`);

      const inv = await trx.selectFrom('invoices').select('month').where('id', '=', id).executeTakeFirstOrThrow();
      await trx
        .insertInto('payment_events')
        .values({
          id: ctx.commandId,
          tenant_id: tenantId,
          student_id: p.studentId,
          invoice_id: id,
          month: inv.month,
          kind: 'credit',
          amount: p.amount,
          client_ts: ctx.clientTs,
          effective_ts: await effectiveTs(trx, ctx.clientTs),
          actor_id: ctx.actor.sub,
        })
        .execute();

      // recompute also re-derives the student's credit (a counted credit event spends it).
      const { before, after } = await this.ledger.recompute(trx, tenantId, id, staff(ctx));
      const balanceAfter = await balanceOf(ctx, p.studentId);
      await ctx.audit.record(trx, {
        tenantId,
        actorType: 'staff',
        actorId: ctx.actor.sub,
        action: 'credit.applied',
        entity: 'invoice',
        entityId: id,
        data: {
          studentId: p.studentId,
          month: p.month,
          creditEventId: ctx.commandId,
          amount: formatMoney(amount),
          balanceBefore: formatMoney(balanceBefore),
          balanceAfter: formatMoney(balanceAfter),
          before,
          after,
        },
      });
      return { entityId: id, data: await resultOf(trx, id) };
    },
  };

  readonly refund: CommandHandler<z.infer<typeof refundSchema>> = {
    type: 'credit.refund',
    permission: Permission.EditInvoices,
    schema: refundSchema,
    apply: async (ctx, p) => {
      const { trx, tenantId } = ctx;
      await assertStudent(trx, p.studentId);
      const amount = parseMoney(p.amount);
      const balanceBefore = await balanceOf(ctx, p.studentId);
      if (amount > balanceBefore) throw new CommandRejection('insufficient_credit', `The student's credit is ${formatMoney(balanceBefore)}`);

      // Cash handed back to the family: a student-level event (no invoice, no month).
      await trx
        .insertInto('payment_events')
        .values({
          id: ctx.commandId,
          tenant_id: tenantId,
          student_id: p.studentId,
          invoice_id: null,
          month: null,
          kind: 'refund',
          amount: p.amount,
          note: p.note,
          client_ts: ctx.clientTs,
          effective_ts: await effectiveTs(trx, ctx.clientTs),
          actor_id: ctx.actor.sub,
        })
        .execute();
      const balanceAfter = await this.ledger.recomputeCredit(trx, tenantId, p.studentId, staff(ctx));
      await ctx.audit.record(trx, {
        tenantId,
        actorType: 'staff',
        actorId: ctx.actor.sub,
        action: 'credit.refunded',
        entity: 'student',
        entityId: p.studentId,
        data: { studentId: p.studentId, refundEventId: ctx.commandId, amount: formatMoney(amount), note: p.note, balanceBefore: formatMoney(balanceBefore), balanceAfter },
      });
      return { entityId: p.studentId, data: { balance: balanceAfter } };
    },
  };

  /**
   * Staff resolution of a derived conflict (R9): records the amount acknowledged, so recompute
   * re-opens the kind only when the derived amount grows beyond it.
   *
   * restore_payment (voided_payment only, ruling R12) never edits the voided event
   * (payment_events is append-only). It appends a new `payment` event with method 'restore',
   * `id` = commandId, `client_ts` = `effective_ts` = server now (raised to the invoice's latest
   * reopen if that is ahead of now, so the restored cash always counts), note
   * `restored <conflict id>`, of the amount still missing, recomputed from the events here:
   * unseen voided PAYMENT cash net of every earlier restore (ledger.unseenVoided). Voided credit
   * is never restored (it already returned to the balance). If nothing is missing (≤ 0, not
   * reachable for an open conflict, which recompute keeps current) nothing is appended and the
   * conflict is resolved `cleared`. The derived amount then drops by the restored amount, so
   * the acknowledged watermark follows it down and only later growth opens a new conflict.
   */
  readonly resolve: CommandHandler<z.infer<typeof resolveSchema>> = {
    type: 'money_conflict.resolve',
    permission: Permission.EditInvoices,
    schema: resolveSchema,
    apply: async (ctx, p) => {
      const { trx, tenantId } = ctx;
      const conflict = await trx
        .selectFrom('money_conflicts')
        .select(['id', 'kind', 'student_id', 'invoice_id', 'amount', 'status'])
        .where('id', '=', p.id)
        .forUpdate()
        .executeTakeFirst();
      if (!conflict) throw new CommandRejection('not_found', 'Conflict not found');
      if (conflict.status !== 'open') throw new CommandRejection('conflict_not_open', 'This conflict is already resolved');
      if (p.action === 'restore_payment' && conflict.kind !== 'voided_payment') {
        throw new CommandRejection('validation_failed', 'restore_payment applies to voided_payment conflicts only');
      }

      const invMoney = async (id: string) =>
        moneyOf(await trx.selectFrom('invoices').select(['gross', 'discount', 'net', 'collected', 'status']).where('id', '=', id).forUpdate().executeTakeFirstOrThrow());
      // Unchanged by an acknowledgement; replaced by the recompute's before/after on a restore.
      let before: InvoiceMoney | null = conflict.invoice_id ? await invMoney(conflict.invoice_id) : null;
      let after = before;

      let resolution: 'acknowledged' | 'payment_restored' | 'cleared' = 'acknowledged';
      let restored = 0n;
      let restoredPaymentEventId: string | null = null;
      if (p.action === 'restore_payment') {
        // voided_payment conflicts are always invoice-bound.
        const inv = await trx.selectFrom('invoices').select(['id', 'month', 'last_reopen_ts']).where('id', '=', conflict.invoice_id!).executeTakeFirstOrThrow();
        restored = unseenVoided(await this.ledger.ledgerEvents(trx, inv.id));
        resolution = restored > 0n ? 'payment_restored' : 'cleared';
        if (restored > 0n) {
          const { rows } = await sql<{ ts: Date }>`select greatest(date_trunc('milliseconds', now()), ${inv.last_reopen_ts}::timestamptz) as ts`.execute(trx);
          const now = rows[0].ts;
          await trx
            .insertInto('payment_events')
            .values({
              id: ctx.commandId,
              tenant_id: tenantId,
              student_id: conflict.student_id,
              invoice_id: inv.id,
              month: inv.month,
              kind: 'payment',
              amount: formatMoney(restored),
              method: 'restore',
              note: `restored ${conflict.id}`,
              client_ts: now,
              effective_ts: now,
              actor_id: ctx.actor.sub,
            })
            .execute();
          restoredPaymentEventId = ctx.commandId;
        }
      }

      // Resolve before recomputing: the recompute then sees the acknowledged watermark (R9) and lowers it
      // to the derived amount that remains after the restore.
      await trx
        .updateTable('money_conflicts')
        .set({
          status: 'resolved',
          resolution,
          resolved_by: ctx.actor.sub,
          resolved_at: sql<Date>`now()`,
          acknowledged_amount: resolution === 'cleared' ? null : conflict.amount,
        })
        .where('id', '=', conflict.id)
        .execute();
      if (restoredPaymentEventId) ({ before, after } = await this.ledger.recompute(trx, tenantId, conflict.invoice_id!, staff(ctx)));

      await ctx.audit.record(trx, {
        tenantId,
        actorType: 'staff',
        actorId: ctx.actor.sub,
        action: 'money_conflict.resolved',
        entity: 'money_conflict',
        entityId: conflict.id,
        data: {
          kind: conflict.kind,
          studentId: conflict.student_id,
          invoiceId: conflict.invoice_id,
          resolution,
          amount: conflict.amount,
          restoredAmount: p.action === 'restore_payment' ? formatMoney(restored) : null,
          restoredPaymentEventId,
          before,
          after,
        },
      });
      return { entityId: conflict.id, data: { status: 'resolved', resolution, invoiceId: conflict.invoice_id, restoredPaymentEventId } };
    },
  };
}
