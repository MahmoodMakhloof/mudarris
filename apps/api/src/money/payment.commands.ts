import { Injectable, Logger, OnModuleInit } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { z } from 'zod';
import { zMonth } from '../common/dates';
import { formatMoney, parseMoney, sumMoney, zCommandAmount, zMoney } from '../common/money';
import { zUuid } from '../common/uuid';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandContext, type CommandHandler, CommandRejection } from '../sync/commands/command.types';
import { InvoiceLedger } from './invoice-ledger.service';
import { reopenEffectiveTs, voidedBy } from './ledger';
import { assertMoneyMonth, assertStudent, resultOf, staff } from './money.helpers';

/**
 * The server-side ordering time of a money event: the client clock, but never more than
 * 5 minutes ahead of the server (a fast device cannot jump ahead of later reopens).
 */
export async function effectiveTs(trx: Transaction<DB>, clientTs: Date): Promise<Date> {
  const { rows } = await sql<{ ts: Date }>`select least(${clientTs}::timestamptz, date_trunc('milliseconds', now()) + interval '5 minutes') as ts`.execute(trx);
  return rows[0].ts;
}

const optionalText = z
  .string()
  .trim()
  .max(500)
  .optional()
  .transform((s) => s || null);

const recordSchema = z
  .object({
    studentId: zUuid,
    month: zMonth,
    amount: zCommandAmount,
    method: z.enum(['cash', 'instapay', 'wallet', 'other']).default('cash'),
    note: optionalText,
  })
  .strict();

/** R13: at most this many seen event ids per reopen (an invoice-month never has more counted events in practice). */
export const MAX_SEEN_EVENT_IDS = 200;

const reopenSchema = z
  .object({
    studentId: zUuid,
    month: zMonth,
    /** Audit / cross-check only (R13): the `collected` the device showed. */
    seenCollected: zMoney,
    /** R13: ids of the counted payment/credit events the device showed (local state incl. its own outbox). */
    seenEventIds: z.array(zUuid).max(MAX_SEEN_EVENT_IDS),
    reason: optionalText,
  })
  .strict();

/**
 * payment.record / payment.reopen (spec §5, SYNC_ARCHITECTURE §3.3). Events are appended,
 * never changed; the invoice state is re-derived from the full event set, ordered by
 * client time (effective_ts), so arrival order across offline devices decides nothing.
 */
@Injectable()
export class PaymentCommands implements OnModuleInit {
  private readonly logger = new Logger(PaymentCommands.name);

  constructor(
    private readonly commands: CommandRegistry,
    private readonly ledger: InvoiceLedger,
  ) {}

  onModuleInit(): void {
    this.commands.register(this.record);
    this.commands.register(this.reopen as CommandHandler);
  }

  /** The (student, month) invoice id, created (even unbillable) when missing. */
  private async ensure(ctx: CommandContext, studentId: string, month: string): Promise<string> {
    const ensured = await this.ledger.ensureInvoice(ctx.trx, ctx.tenantId, studentId, month, 'payment', { allowUnbillable: true, actor: staff(ctx) });
    // With allowUnbillable ensureInvoice always yields an invoice; never let a surprise become a 500/retry loop.
    if (!ensured) throw new CommandRejection('not_billable', 'No invoice could be created for this month');
    return ensured.id;
  }

  readonly record: CommandHandler<z.infer<typeof recordSchema>> = {
    type: 'payment.record',
    permission: Permission.CollectPayments,
    schema: recordSchema,
    apply: async (ctx, p) => {
      const { trx, tenantId } = ctx;
      await assertStudent(trx, p.studentId);
      await assertMoneyMonth(trx, p.month);
      // Never refuse money: a missing, unbillable or cancelled invoice still takes the payment.
      const id = await this.ensure(ctx, p.studentId, p.month);
      const effective = await effectiveTs(trx, ctx.clientTs);
      await trx
        .insertInto('payment_events')
        .values({
          id: ctx.commandId,
          tenant_id: tenantId,
          student_id: p.studentId,
          invoice_id: id,
          month: p.month,
          kind: 'payment',
          amount: p.amount,
          method: p.method,
          note: p.note,
          client_ts: ctx.clientTs,
          effective_ts: effective,
          actor_id: ctx.actor.sub,
        })
        .execute();

      // A payment older than the latest reopen is stored but not counted; recompute derives
      // the invoice's voided_payment conflict from the event set (R13).
      const { before, after } = await this.ledger.recompute(trx, tenantId, id, staff(ctx));
      await ctx.audit.record(trx, {
        tenantId,
        actorType: 'staff',
        actorId: ctx.actor.sub,
        action: 'payment.recorded',
        entity: 'invoice',
        entityId: id,
        data: { studentId: p.studentId, month: p.month, paymentEventId: ctx.commandId, amount: formatMoney(parseMoney(p.amount)), method: p.method, before, after },
      });
      return { entityId: id, data: await resultOf(trx, id) };
    },
  };

  readonly reopen: CommandHandler<z.infer<typeof reopenSchema>> = {
    type: 'payment.reopen',
    permission: Permission.EditInvoices,
    schema: reopenSchema,
    apply: async (ctx, p) => {
      const { trx, tenantId } = ctx;
      await assertStudent(trx, p.studentId);
      await assertMoneyMonth(trx, p.month);
      // R8: a reopen of a month whose invoice this server has not created yet creates it (no lost reopen).
      const id = await this.ensure(ctx, p.studentId, p.month);
      const inv = await trx.selectFrom('invoices').select(['last_reopen_ts']).where('id', '=', id).executeTakeFirstOrThrow();
      const events = await this.ledger.ledgerEvents(trx, id);

      // R13: the seen events this invoice has; any other id (another invoice's, or one not on the
      // server yet) is stored as sent but never moves the reopen time.
      const seenIds = [...new Set(p.seenEventIds)];
      const byId = new Map(events.filter((e) => e.kind !== 'reopen').map((e) => [e.id, e]));
      const seen = seenIds.flatMap((sid) => byId.get(sid) ?? []);
      const unknown = seenIds.filter((sid) => !byId.has(sid));
      if (unknown.length) {
        this.logger.warn(`reopen ${ctx.commandId} (tenant ${tenantId}, invoice ${id}): ${unknown.length} seen event id(s) not on this invoice: ${unknown.slice(0, 5).join(', ')}`);
      }
      const seenSum = sumMoney(seen.map((e) => e.amount ?? 0n));
      const seenCollected = parseMoney(p.seenCollected);
      if (seenSum !== seenCollected) {
        this.logger.warn(`reopen ${ctx.commandId} (tenant ${tenantId}, invoice ${id}): seenCollected ${formatMoney(seenCollected)} != sum of seen events ${formatMoney(seenSum)}`);
      }

      // Stored: the clamped client time. The ledger derives the reopen's effective time from the event
      // set (R15: max(stored, newest seen event present + 1 ms)), so a seen event arriving later still
      // moves it; `effective` here is that derivation over what is present now (audit `voided`).
      const clamped = await effectiveTs(trx, ctx.clientTs);
      const effective = reopenEffectiveTs(clamped, seen);
      const voided = voidedBy(effective, events, inv.last_reopen_ts);
      await trx
        .insertInto('payment_events')
        .values({
          id: ctx.commandId,
          tenant_id: tenantId,
          student_id: p.studentId,
          invoice_id: id,
          month: p.month,
          kind: 'reopen',
          amount: null,
          method: null,
          note: p.reason,
          seen_collected: p.seenCollected,
          seen_event_ids: JSON.stringify(seenIds),
          client_ts: ctx.clientTs,
          effective_ts: clamped,
          actor_id: ctx.actor.sub,
        })
        .execute();

      // Payment events it voided without seeing them become the derived voided_payment conflict (recompute, R13).
      const { before, after } = await this.ledger.recompute(trx, tenantId, id, staff(ctx));
      await ctx.audit.record(trx, {
        tenantId,
        actorType: 'staff',
        actorId: ctx.actor.sub,
        action: 'payment.reopened',
        entity: 'invoice',
        entityId: id,
        data: {
          studentId: p.studentId,
          month: p.month,
          reopenEventId: ctx.commandId,
          seenCollected: formatMoney(seenCollected),
          seenSum: formatMoney(seenSum),
          seenEventIds: seenIds,
          unknownSeenEventIds: unknown,
          voided: formatMoney(voided),
          reason: p.reason,
          before,
          after,
        },
      });
      return { entityId: id, data: await resultOf(trx, id) };
    },
  };
}
