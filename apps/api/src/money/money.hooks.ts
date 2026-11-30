import { Injectable, Logger, OnModuleInit } from '@nestjs/common';
import { sql } from 'kysely';
import { monthOf } from '../common/dates';
import { CommandRegistry } from '../sync/commands/command.registry';
import type { CommandContext } from '../sync/commands/command.types';
import { toRejection } from '../sync/commands/rejections';
import { invoiceId } from './money-ids';
import { staff } from './money.helpers';
import { Repricer } from './repricer';

/** Payload fields (as parsed by the 2a handlers) that change what a student/group/tenant bills. */
const STUDENT_BILLING_FIELDS = ['groupId', 'discountType', 'discountValue', 'discountIsPercent', 'isPrivate', 'customMonthlyFee', 'joinDate'];
const GROUP_BILLING_FIELDS = ['billingMode', 'pricePerMonth', 'pricePerSession'];
const PROFILE_BILLING_FIELDS = ['siblingDiscountPercent', 'halfMonthThreshold'];

type Patch = { id?: string; fields: Record<string, unknown> };
/** attendance.mark / attendance.clear payload (as parsed by the 2a handler). */
type AttendanceKey = { studentId: string; groupId: string; date: string };

const touches = (p: Patch, keys: string[]): boolean => keys.some((k) => p.fields[k] !== undefined);

/**
 * Repricing after the 2a edits that change billing (ruling R4). The 2a modules stay unaware of
 * money: the hooks live here and run inside the edit's savepoint, so the edit and its repricing
 * commit or roll back together.
 */
@Injectable()
export class MoneyHooks implements OnModuleInit {
  private readonly logger = new Logger(MoneyHooks.name);

  constructor(
    private readonly commands: CommandRegistry,
    private readonly repricer: Repricer,
  ) {}

  onModuleInit(): void {
    this.commands.afterApply('student.patch', async (ctx: CommandContext, payload) => {
      const p = payload as Patch;
      if (p.id && touches(p, STUDENT_BILLING_FIELDS)) await this.repricer.repriceStudent(ctx.trx, ctx.tenantId, p.id, 'student_changed', staff(ctx));
    });
    this.commands.afterApply('group.patch', async (ctx: CommandContext, payload) => {
      const p = payload as Patch;
      if (p.id && touches(p, GROUP_BILLING_FIELDS)) await this.repricer.repriceGroup(ctx.trx, ctx.tenantId, p.id, 'group_changed', staff(ctx));
    });
    this.commands.afterApply('profile.patch', async (ctx: CommandContext, payload) => {
      if (touches(payload as Patch, PROFILE_BILLING_FIELDS)) await this.repricer.repriceTenant(ctx.trx, ctx.tenantId, 'rules_changed', staff(ctx));
    });
    this.commands.afterApply('attendance.mark', (ctx, payload) => this.onAttendance(ctx, payload as AttendanceKey));
    this.commands.afterApply('attendance.clear', (ctx, payload) => this.onAttendance(ctx, payload as AttendanceKey));
  }

  /**
   * Per-session invoices follow attendance (Task 8). R10: offline attendance work must never be
   * lost to a money side effect, so a money-side rejection (anything the engine would store as a
   * rejection: CommandRejection, 4xx HttpException, mapped pg error) is rolled back to this hook's
   * own savepoint, audited `invoice.refresh_skipped` in the same transaction and logged: the mark
   * applies and the invoice is left as it was (the next mark of that month catches it up).
   * Anything else (connection loss, serialization) is transient and still propagates (retry).
   */
  private async onAttendance(ctx: CommandContext, p: AttendanceKey): Promise<void> {
    await sql`savepoint money_attendance`.execute(ctx.trx);
    try {
      await this.repricer.refreshSessions(ctx.trx, ctx.tenantId, p.studentId, monthOf(p.date), staff(ctx));
      await sql`release savepoint money_attendance`.execute(ctx.trx);
    } catch (err) {
      const rejection = toRejection(err);
      if (!rejection) throw err;
      await sql`rollback to savepoint money_attendance`.execute(ctx.trx);
      await sql`release savepoint money_attendance`.execute(ctx.trx);
      await ctx.audit.record(ctx.trx, {
        tenantId: ctx.tenantId,
        actorType: 'staff',
        actorId: ctx.actor.sub,
        action: 'invoice.refresh_skipped',
        entity: 'invoice',
        entityId: invoiceId(p.studentId, monthOf(p.date)),
        data: { studentId: p.studentId, month: monthOf(p.date), code: rejection.code },
      });
      this.logger.warn(
        `attendance ${ctx.commandId} (tenant ${ctx.tenantId}): invoice refresh for student ${p.studentId} ${monthOf(p.date)} skipped (${rejection.code}); the mark applied`,
      );
    }
  }
}
