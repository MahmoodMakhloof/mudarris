import type { Logger } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { addMonths } from '../common/dates';
import { formatMoney, maxMoney, parseMoney } from '../common/money';
import type { DB } from '../db/schema';
import { type CommandContext, CommandRejection } from '../sync/commands/command.types';
import { toRejection } from '../sync/commands/rejections';
import type { AuditActor } from './invoice-ledger.service';

/** The tenant's current calendar month (YYYY-MM) in its profile time zone. */
export async function tenantCurrentMonth(trx: Transaction<DB>): Promise<string> {
  const row = await trx.selectFrom('teacher_profiles').select(sql<string>`to_char(now() at time zone timezone, 'YYYY-MM')`.as('month')).executeTakeFirst();
  if (!row) throw new CommandRejection('validation_failed', 'teacher profile is missing');
  return row.month;
}

/** Earliest month any money command may name. */
export const MIN_MONEY_MONTH = '2020-01';

/**
 * A money command may name any month from MIN_MONEY_MONTH up to the tenant's current
 * month + 2 (parents prepay), the current month taken in the profile time zone.
 */
export async function assertMoneyMonth(trx: Transaction<DB>, month: string): Promise<void> {
  const max = addMonths(await tenantCurrentMonth(trx), 2);
  if (month < MIN_MONEY_MONTH || month > max) {
    throw new CommandRejection('validation_failed', `month must be between ${MIN_MONEY_MONTH} and ${max}`);
  }
}

/** The student must exist in the tenant (RLS); soft-deleted students are included (never refuse money). */
export async function assertStudent(trx: Transaction<DB>, studentId: string): Promise<void> {
  const s = await trx.selectFrom('students').select('id').where('id', '=', studentId).executeTakeFirst();
  if (!s) throw new CommandRejection('not_found', 'Student not found');
}

/** The command result: the invoice's derived money state after the write. */
export async function resultOf(trx: Transaction<DB>, id: string): Promise<{ status: string; collected: string; remaining: string; overpaid: string }> {
  const inv = await trx.selectFrom('invoices').select(['net', 'collected', 'overpaid', 'status']).where('id', '=', id).executeTakeFirstOrThrow();
  const remaining = inv.status === 'cancelled' ? 0n : maxMoney(0n, parseMoney(inv.net) - parseMoney(inv.collected));
  return { status: inv.status, collected: inv.collected, remaining: formatMoney(remaining), overpaid: inv.overpaid };
}

/** The audit actor of a money command: the staff user who sent it. */
export const staff = (ctx: CommandContext): AuditActor => ({ type: 'staff', id: ctx.actor.sub });

/** What an `invoice.refresh_skipped` audit names: the triggering command type and the scope left unrefreshed. */
export interface SkippedRefresh {
  trigger: string;
  entity: string;
  entityId: string;
  data: Record<string, unknown>;
}

/**
 * Runs the money side effect of an edit (repricing / per-session refresh) in its own nested
 * savepoint (R10/R11, M3). Offline work must never be lost to a money side effect, so a
 * money-side rejection (anything the engine would store as a rejection: CommandRejection, 4xx
 * HttpException, mapped pg error) is rolled back to this savepoint, audited
 * `invoice.refresh_skipped` (with the rejection code) in the same transaction and logged: the
 * edit applies and the invoices are left as they were (the next edit or repricing of the same
 * scope catches them up). Anything else (connection loss, serialization) is transient and still
 * propagates (retry of the whole batch). Returns `{ skipped: true }` when the refresh was skipped.
 */
export async function guardMoneyRefresh<T>(
  ctx: CommandContext,
  logger: Logger,
  skipped: SkippedRefresh,
  fn: () => Promise<T>,
): Promise<{ skipped: false; value: T } | { skipped: true }> {
  await sql`savepoint money_refresh`.execute(ctx.trx);
  try {
    const value = await fn();
    await sql`release savepoint money_refresh`.execute(ctx.trx);
    return { skipped: false, value };
  } catch (err) {
    const rejection = toRejection(err);
    if (!rejection) throw err;
    await sql`rollback to savepoint money_refresh`.execute(ctx.trx);
    await sql`release savepoint money_refresh`.execute(ctx.trx);
    await ctx.audit.record(ctx.trx, {
      tenantId: ctx.tenantId,
      actorType: 'staff',
      actorId: ctx.actor.sub,
      action: 'invoice.refresh_skipped',
      entity: skipped.entity,
      entityId: skipped.entityId,
      data: { ...skipped.data, trigger: skipped.trigger, code: rejection.code },
    });
    logger.warn(
      `${skipped.trigger} ${ctx.commandId} (tenant ${ctx.tenantId}): money refresh of ${skipped.entity} ${skipped.entityId} skipped (${rejection.code}); the edit applied`,
    );
    return { skipped: true };
  }
}
