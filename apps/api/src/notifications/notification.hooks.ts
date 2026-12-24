import { Inject, Injectable, Logger, OnModuleInit } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { CLOCK, type Clock } from '../common/clock';
import { tenantTodaySql } from '../common/dates';
import { guardSavepoint } from '../common/savepoint-guard';
import { formatMoney, parseMoney } from '../common/money';
import type { DB } from '../db/schema';
import { InvoiceLedger } from '../money/invoice-ledger.service';
import { deriveInvoiceState } from '../money/ledger';
import { sessionRowId } from '../sessions/session-ids';
import { CommandRegistry } from '../sync/commands/command.registry';
import type { CommandContext } from '../sync/commands/command.types';
import { copy } from './copy';
import { NotificationService } from './notification.service';

/** Attendance/homework older than this many days before tenant-local today is a backfill: never notified. */
export const BACKFILL_DAYS = 2;

/**
 * Runs a notification side effect in its own nested savepoint (guardSavepoint). A notification bug must
 * never reject or retry the change that caused it, so ANY error rolls back to the savepoint, is logged and
 * swallowed. A later failure of the enclosing command still rolls the notification back with it.
 */
export function guardNotification(
  trx: Transaction<DB>,
  logger: Logger,
  savepoint: 'notify' | 'notify_exam',
  what: string,
  fn: () => Promise<void>,
): Promise<void> {
  return guardSavepoint(trx, logger, savepoint, what, fn);
}

type PaymentPayload = { studentId: string; month: string; amount: string };
type ExtraPayload = PaymentPayload & { title: string };
type SessionPayload = { studentId: string; groupId: string; date: string; status: string };

/**
 * Family notifications from staff commands (after-apply hooks, inside the command savepoint, never on
 * replay): payment.record → payment_recorded and invoice.add_extra → invoice_extra (parent only), attendance.mark → attendance_present/absent,
 * homework.mark → homework.
 */
@Injectable()
export class NotificationHooks implements OnModuleInit {
  private readonly logger = new Logger(NotificationHooks.name);

  constructor(
    private readonly commands: CommandRegistry,
    private readonly notifications: NotificationService,
    private readonly ledger: InvoiceLedger,
    @Inject(CLOCK) private readonly clock: Clock,
  ) {}

  onModuleInit(): void {
    this.commands.afterApply('payment.record', (ctx, payload, result) =>
      this.guarded(ctx, 'payment.record', () => this.onPayment(ctx, payload as PaymentPayload, result)),
    );
    this.commands.afterApply('invoice.add_extra', (ctx, payload, result) =>
      this.guarded(ctx, 'invoice.add_extra', () => this.onExtra(ctx, payload as ExtraPayload, result)),
    );
    this.commands.afterApply('attendance.mark', (ctx, payload) =>
      this.guarded(ctx, 'attendance.mark', () => this.onSession(ctx, 'attendance', payload as SessionPayload)),
    );
    this.commands.afterApply('homework.mark', (ctx, payload) =>
      this.guarded(ctx, 'homework.mark', () => this.onSession(ctx, 'homework', payload as SessionPayload)),
    );
  }

  private guarded(ctx: CommandContext, type: string, fn: () => Promise<void>): Promise<void> {
    return guardNotification(ctx.trx, this.logger, 'notify', `${type} ${ctx.commandId} (tenant ${ctx.tenantId})`, fn);
  }

  /** The student's name, or null when soft-deleted (nothing is notified for a deleted student). */
  private async liveStudentName(trx: Transaction<DB>, studentId: string): Promise<string | null> {
    const s = await trx.selectFrom('students').select(['name', 'deleted_at']).where('id', '=', studentId).executeTakeFirst();
    return s && s.deleted_at === null ? s.name : null;
  }

  private async onPayment(ctx: CommandContext, p: PaymentPayload, result: { entityId?: string; data?: object }): Promise<void> {
    const { trx, tenantId } = ctx;
    const invoiceId = result.entityId;
    if (!invoiceId) return;
    // Only a counted payment is announced: one older than the latest reopen is for staff to resolve first.
    const inv = await trx.selectFrom('invoices').select(['net', 'cancelled_at']).where('id', '=', invoiceId).executeTakeFirstOrThrow();
    // M8: a cancelled invoice reports remaining 0.00, which the copy would render as "paid in full".
    // The money is still taken; staff resolve it, the family is not told.
    if (inv.cancelled_at != null) return;
    const state = deriveInvoiceState(parseMoney(inv.net), inv.cancelled_at != null, await this.ledger.ledgerEvents(trx, invoiceId));
    if (!state.countedIds.includes(ctx.commandId)) return;
    const student = await this.liveStudentName(trx, p.studentId);
    if (student === null) return;

    const voice = await this.notifications.voice(trx);
    const remaining = (result.data as { remaining?: string } | undefined)?.remaining ?? '0.00';
    await this.notifications.enqueue(
      trx,
      tenantId,
      {
        recipient: 'family',
        kind: 'payment_recorded',
        studentId: p.studentId,
        audience: 'parent',
        rendered: copy.paymentRecorded(voice, {
          student,
          month: p.month,
          amount: formatMoney(parseMoney(p.amount)),
          remaining: formatMoney(parseMoney(remaining)),
        }),
        data: { studentId: p.studentId, month: p.month, invoiceId },
        dedupeKey: `payment|${ctx.commandId}`,
      },
      new Date(this.clock()),
      voice,
    );
  }

  private async onExtra(ctx: CommandContext, p: ExtraPayload, result: { entityId?: string; data?: object }): Promise<void> {
    const student = await this.liveStudentName(ctx.trx, p.studentId);
    if (student === null || !result.entityId) return;
    const voice = await this.notifications.voice(ctx.trx);
    const remaining = (result.data as { remaining?: string } | undefined)?.remaining ?? '0.00';
    await this.notifications.enqueue(
      ctx.trx,
      ctx.tenantId,
      {
        recipient: 'family',
        kind: 'invoice_extra',
        studentId: p.studentId,
        audience: 'parent',
        rendered: copy.invoiceExtra(voice, { student, month: p.month, title: p.title, amount: formatMoney(parseMoney(p.amount)), remaining }),
        data: { studentId: p.studentId, month: p.month, invoiceId: result.entityId },
        dedupeKey: `extra|${ctx.commandId}`,
      },
      new Date(this.clock()),
      voice,
    );
  }

  private async onSession(ctx: CommandContext, kind: 'attendance' | 'homework', p: SessionPayload): Promise<void> {
    const { trx, tenantId } = ctx;
    const student = await this.liveStudentName(trx, p.studentId);
    if (student === null) return;
    const voice = await this.notifications.voice(trx);
    const now = new Date(this.clock());
    const { rows } = await sql<{ backfill: boolean }>`
      select ${p.date}::date < ${tenantTodaySql(voice.timezone, now.toISOString())} - ${BACKFILL_DAYS}::int as backfill`.execute(trx);
    if (rows[0].backfill) return;

    const rowId = sessionRowId(kind, p.studentId, p.groupId, p.date);
    const data = { studentId: p.studentId, groupId: p.groupId, date: p.date };
    const dedupeKey = `${kind}|${rowId}|${p.status}`;
    const n =
      kind === 'attendance'
        ? {
            kind: p.status === 'absent' ? ('attendance_absent' as const) : ('attendance_present' as const),
            rendered: copy.attendance(voice, { student, date: p.date, status: p.status as 'present' | 'late' | 'absent' }),
          }
        : {
            kind: 'homework' as const,
            rendered: copy.homework(voice, { student, date: p.date, status: p.status as 'not_submitted' | 'done' | 'not_done' | 'late' }),
          };
    await this.notifications.enqueue(trx, tenantId, { recipient: 'family', studentId: p.studentId, audience: 'both', data, dedupeKey, ...n }, now, voice);
  }
}
