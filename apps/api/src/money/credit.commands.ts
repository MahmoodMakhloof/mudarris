import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import { zMonth } from '../common/dates';
import { formatMoney, parseMoney, sumMoney, zCommandAmount } from '../common/money';
import { zUuid } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandContext, type CommandHandler, CommandRejection } from '../sync/commands/command.types';
import { type InvoiceMoney, InvoiceLedger, moneyOf } from './invoice-ledger.service';
import { type LedgerEvent, unseenVoidedEvents } from './ledger';
import { restoreEventId } from './money-ids';
import { assertMoneyMonth, assertStudent, resultOf, staff } from './money.helpers';
import { effectiveTs } from './payment.commands';

const applySchema = z.object({ studentId: zUuid, month: zMonth, amount: zCommandAmount }).strict();

const refundSchema = z
  .object({
    studentId: zUuid,
    amount: zCommandAmount,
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
 * credit.apply / credit.refund / money_conflict.resolve (all edit_invoices). Credit is spent by
 * itself (V-ADVANCE, InvoiceLedger.spendCredit); credit.apply is for a month it was taken off by
 * hand. Every change is an appended payment event; balances and conflicts are re-derived (R7)
 * from the event set.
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
      const effective = await effectiveTs(trx, ctx.clientTs);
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
          effective_ts: effective,
          actor_id: ctx.actor.sub,
        })
        .execute();

      // recompute also re-derives the student's credit (a counted credit event spends it).
      const { before, after } = await this.ledger.recompute(trx, tenantId, id, staff(ctx));
      const balanceAfter = await balanceOf(ctx, p.studentId);
      // M2: a credit event older than the invoice's latest reopen is stored but voided at once
      // (ordered by clientTs like payments): it spends nothing and pays nothing.
      const { last_reopen_ts: lastReopen } = await trx.selectFrom('invoices').select('last_reopen_ts').where('id', '=', id).executeTakeFirstOrThrow();
      const counted = lastReopen == null || effective.getTime() >= lastReopen.getTime();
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
          counted,
          before,
          after,
        },
      });
      return { entityId: id, data: { ...(await resultOf(trx, id)), counted } };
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
      await this.ledger.settleOverpayments(trx, tenantId, p.studentId, staff(ctx), { refunded: amount, left: parseMoney(balanceAfter) });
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
   * Staff resolution of a derived conflict.
   *
   * overpayment / credit_overdrawn (R9): `acknowledge` records the amount acknowledged
   * (acknowledged_amount), so recompute re-opens the kind only when the derived amount grows
   * beyond it. restore_payment → validation_failed.
   *
   * voided_payment (R13, per event): the conflict covers `event_ids`, the unseen, unrestored,
   * unacknowledged voided payment events (re-derived here, so an event seen or restored since
   * is skipped).
   * - `acknowledge` stores those ids (acknowledged_event_ids): accepted as lost / settled outside
   *   the system; they are never flagged again, while a later newly voided event opens a new
   *   conflict holding only that event.
   * - `restore_payment` appends ONE restore event per event: a `payment`, method 'restore',
   *   id = restoreEventId(commandId, eventId), restores_event_id = the event (partial unique →
   *   exactly once), amount = that event's amount, client_ts = effective_ts = server now (raised to
   *   the invoice's latest reopen if that is ahead, so it always counts), note
   *   `restored <conflict id>`. Credits are never in the conflict, so voided credit is never
   *   turned into cash. Nothing left to restore → resolved `cleared`, nothing appended.
   */
  readonly resolve: CommandHandler<z.infer<typeof resolveSchema>> = {
    type: 'money_conflict.resolve',
    permission: Permission.EditInvoices,
    schema: resolveSchema,
    apply: async (ctx, p) => {
      const { trx, tenantId } = ctx;
      // Lock order as in recompute (R15): the invoice row first, then the conflict.
      const key = await trx.selectFrom('money_conflicts').select(['invoice_id']).where('id', '=', p.id).executeTakeFirst();
      if (key?.invoice_id) await trx.selectFrom('invoices').select('id').where('id', '=', key.invoice_id).forUpdate().executeTakeFirst();
      const conflict = await trx
        .selectFrom('money_conflicts')
        .select(['id', 'kind', 'student_id', 'invoice_id', 'amount', 'status', 'event_ids'])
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
      let targets: LedgerEvent[] = [];
      const restoredPaymentEventIds: string[] = [];
      if (conflict.kind === 'voided_payment') {
        // voided_payment conflicts are always invoice-bound. The events still qualifying, limited to what the conflict showed.
        const events = await this.ledger.ledgerEvents(trx, conflict.invoice_id!);
        const acknowledged = await this.ledger.acknowledgedVoidedEventIds(trx, conflict.invoice_id!);
        const shown = new Set(conflict.event_ids ?? []);
        targets = unseenVoidedEvents(events).filter((e) => !acknowledged.has(e.id) && (conflict.event_ids == null || shown.has(e.id)));
        if (targets.length === 0) resolution = 'cleared';
        else if (p.action === 'restore_payment') resolution = 'payment_restored';
      }

      if (resolution === 'payment_restored') {
        const inv = await trx.selectFrom('invoices').select(['id', 'month', 'last_reopen_ts']).where('id', '=', conflict.invoice_id!).executeTakeFirstOrThrow();
        const { rows } = await sql<{ ts: Date }>`select greatest(date_trunc('milliseconds', now()), ${inv.last_reopen_ts}::timestamptz) as ts`.execute(trx);
        const now = rows[0].ts;
        for (const e of targets) {
          const id = restoreEventId(ctx.commandId, e.id);
          await trx
            .insertInto('payment_events')
            .values({
              id,
              tenant_id: tenantId,
              student_id: conflict.student_id,
              invoice_id: inv.id,
              month: inv.month,
              kind: 'payment',
              amount: formatMoney(e.amount!),
              method: 'restore',
              restores_event_id: e.id,
              note: `restored ${conflict.id}`,
              client_ts: now,
              effective_ts: now,
              actor_id: ctx.actor.sub,
            })
            .execute();
          restoredPaymentEventIds.push(id);
        }
      }

      const eventIds = targets.map((e) => e.id);
      // Resolve before recomputing: the recompute then sees the acknowledgement (R9 watermark / R13 event ids).
      await trx
        .updateTable('money_conflicts')
        .set({
          status: 'resolved',
          resolution,
          resolved_by: ctx.actor.sub,
          resolved_at: sql<Date>`now()`,
          ...(conflict.kind === 'voided_payment'
            ? { acknowledged_event_ids: resolution === 'acknowledged' ? JSON.stringify(eventIds) : null, ...(eventIds.length ? { event_ids: JSON.stringify(eventIds) } : {}) }
            : { acknowledged_amount: conflict.amount }),
        })
        .where('id', '=', conflict.id)
        .where('status', '=', 'open')
        .execute();
      if (conflict.invoice_id && conflict.kind === 'voided_payment') ({ before, after } = await this.ledger.recompute(trx, tenantId, conflict.invoice_id, staff(ctx)));

      const restoredAmount = resolution === 'payment_restored' ? formatMoney(sumMoney(targets.map((e) => e.amount!))) : p.action === 'restore_payment' ? '0.00' : null;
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
          eventIds: conflict.kind === 'voided_payment' ? eventIds : null,
          restoredAmount,
          restoredPaymentEventIds,
          before,
          after,
        },
      });
      return { entityId: conflict.id, data: { status: 'resolved', resolution, invoiceId: conflict.invoice_id, restoredPaymentEventIds } };
    },
  };
}
