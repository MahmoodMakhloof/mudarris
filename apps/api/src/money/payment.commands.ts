import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { z } from 'zod';
import { addMonths, zMonth } from '../common/dates';
import { formatMoney, maxMoney, parseMoney, zMoney, zPositiveMoney } from '../common/money';
import { zUuid } from '../common/uuid';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandContext, type CommandHandler, CommandRejection } from '../sync/commands/command.types';
import { type AuditActor, InvoiceLedger } from './invoice-ledger.service';
import { type LedgerEvent, voidedBy } from './ledger';
import { invoiceId } from './money-ids';

/** Earliest month any money command may name. */
export const MIN_MONEY_MONTH = '2020-01';

/**
 * A money command may name any month from MIN_MONEY_MONTH up to the tenant's current
 * month + 2 (parents prepay), the current month taken in the profile time zone.
 */
export async function assertMoneyMonth(trx: Transaction<DB>, month: string): Promise<void> {
  const row = await trx.selectFrom('teacher_profiles').select(sql<string>`to_char(now() at time zone timezone, 'YYYY-MM')`.as('month')).executeTakeFirst();
  if (!row) throw new CommandRejection('validation_failed', 'teacher profile is missing');
  const max = addMonths(row.month, 2);
  if (month < MIN_MONEY_MONTH || month > max) {
    throw new CommandRejection('validation_failed', `month must be between ${MIN_MONEY_MONTH} and ${max}`);
  }
}

/**
 * The server-side ordering time of a money event: the client clock, but never more than
 * 5 minutes ahead of the server (a fast device cannot jump ahead of later reopens).
 */
export async function effectiveTs(trx: Transaction<DB>, clientTs: Date): Promise<Date> {
  const { rows } = await sql<{ ts: Date }>`select least(${clientTs}::timestamptz, date_trunc('milliseconds', now()) + interval '5 minutes') as ts`.execute(trx);
  return rows[0].ts;
}

/** The student must exist in the tenant (RLS); soft-deleted students are included (never refuse money). */
async function assertStudent(trx: Transaction<DB>, studentId: string): Promise<void> {
  const s = await trx.selectFrom('students').select('id').where('id', '=', studentId).executeTakeFirst();
  if (!s) throw new CommandRejection('not_found', 'Student not found');
}

/** Every payment/credit/reopen event of the invoice as ledger input. */
async function ledgerEvents(trx: Transaction<DB>, id: string): Promise<LedgerEvent[]> {
  const rows = await trx
    .selectFrom('payment_events')
    .select(['id', 'kind', 'amount', 'effective_ts'])
    .where('invoice_id', '=', id)
    .where('kind', 'in', ['payment', 'credit', 'reopen'])
    .execute();
  return rows.map((e) => ({ id: e.id, kind: e.kind as LedgerEvent['kind'], amount: e.amount == null ? null : parseMoney(e.amount), effectiveTs: e.effective_ts }));
}

/** The command result: the invoice's derived money state after the write. */
async function resultOf(trx: Transaction<DB>, id: string): Promise<{ status: string; collected: string; remaining: string; overpaid: string }> {
  const inv = await trx.selectFrom('invoices').select(['net', 'collected', 'overpaid', 'status']).where('id', '=', id).executeTakeFirstOrThrow();
  const remaining = inv.status === 'cancelled' ? 0n : maxMoney(0n, parseMoney(inv.net) - parseMoney(inv.collected));
  return { status: inv.status, collected: inv.collected, remaining: formatMoney(remaining), overpaid: inv.overpaid };
}

const staff = (ctx: CommandContext): AuditActor => ({ type: 'staff', id: ctx.actor.sub });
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
    amount: zPositiveMoney,
    method: z.enum(['cash', 'instapay', 'wallet', 'other']).default('cash'),
    note: optionalText,
  })
  .strict();

const reopenSchema = z
  .object({
    studentId: zUuid,
    month: zMonth,
    seenCollected: zMoney,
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
  constructor(
    private readonly commands: CommandRegistry,
    private readonly ledger: InvoiceLedger,
  ) {}

  onModuleInit(): void {
    this.commands.register(this.record);
    this.commands.register(this.reopen as CommandHandler);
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
      const ensured = await this.ledger.ensureInvoice(trx, tenantId, p.studentId, p.month, 'payment', { allowUnbillable: true, actor: staff(ctx) });
      const id = ensured?.id ?? invoiceId(p.studentId, p.month);
      const inv = await trx.selectFrom('invoices').select(['last_reopen_ts']).where('id', '=', id).executeTakeFirstOrThrow();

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

      // Older than the latest reopen: stored, not counted, and flagged for staff.
      if (inv.last_reopen_ts && effective.getTime() < inv.last_reopen_ts.getTime()) {
        await this.ledger.raiseVoidedPayment(trx, tenantId, staff(ctx), {
          studentId: p.studentId,
          invoiceId: id,
          amount: parseMoney(p.amount),
          paymentEventId: ctx.commandId,
        });
      }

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
      const id = invoiceId(p.studentId, p.month);
      const inv = await trx.selectFrom('invoices').select(['last_reopen_ts']).where('id', '=', id).executeTakeFirst();
      if (!inv) throw new CommandRejection('not_found', 'Invoice not found');

      const effective = await effectiveTs(trx, ctx.clientTs);
      const voided = voidedBy(effective, await ledgerEvents(trx, id), inv.last_reopen_ts);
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
          client_ts: ctx.clientTs,
          effective_ts: effective,
          actor_id: ctx.actor.sub,
        })
        .execute();

      // Payments the reopening device never saw are voided too: flag the difference.
      const seen = parseMoney(p.seenCollected);
      if (voided > seen) {
        await this.ledger.raiseVoidedPayment(trx, tenantId, staff(ctx), { studentId: p.studentId, invoiceId: id, amount: voided - seen, paymentEventId: null });
      }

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
          seenCollected: p.seenCollected,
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
