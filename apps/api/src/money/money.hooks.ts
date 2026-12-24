import { Injectable, Logger, OnModuleInit } from '@nestjs/common';
import { monthOf } from '../common/dates';
import { CommandRegistry } from '../sync/commands/command.registry';
import type { CommandContext } from '../sync/commands/command.types';
import { InvoiceScheduler } from './invoice-scheduler';
import { invoiceId } from './money-ids';
import { guardMoneyRefresh, type SkippedRefresh, staff } from './money.helpers';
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
 * money: the hooks live here and run inside the edit's savepoint, each in its own nested
 * savepoint (guarded): a money rejection rolls back only the money part, never the edit.
 */
@Injectable()
export class MoneyHooks implements OnModuleInit {
  private readonly logger = new Logger(MoneyHooks.name);

  constructor(
    private readonly commands: CommandRegistry,
    private readonly repricer: Repricer,
    private readonly invoices: InvoiceScheduler,
  ) {}

  onModuleInit(): void {
    // Whoever has just become a paying student gets the month's invoice in a moment, not with the next hourly run.
    for (const type of ['student.create', 'pending_registration.convert']) {
      this.commands.afterApply(type, async (ctx: CommandContext) => this.invoices.soon(ctx.tenantId));
    }
    this.commands.afterApply('student.patch', async (ctx: CommandContext, payload) => {
      const p = payload as Patch;
      if (touches(p, [...STUDENT_BILLING_FIELDS, 'status'])) this.invoices.soon(ctx.tenantId);
      if (p.id && touches(p, STUDENT_BILLING_FIELDS)) {
        const id = p.id;
        await this.guarded(ctx, { trigger: 'student.patch', entity: 'student', entityId: id, data: { studentId: id } }, () =>
          this.repricer.repriceStudent(ctx.trx, ctx.tenantId, id, 'student_changed', staff(ctx)),
        );
      }
    });
    this.commands.afterApply('group.patch', async (ctx: CommandContext, payload) => {
      const p = payload as Patch;
      if (p.id && touches(p, GROUP_BILLING_FIELDS)) {
        const id = p.id;
        await this.guarded(ctx, { trigger: 'group.patch', entity: 'group', entityId: id, data: { groupId: id } }, () =>
          this.repricer.repriceGroup(ctx.trx, ctx.tenantId, id, 'group_changed', staff(ctx)),
        );
      }
    });
    this.commands.afterApply('profile.patch', async (ctx: CommandContext, payload) => {
      if (touches(payload as Patch, ['billDay'])) {
        await this.guarded(ctx, { trigger: 'profile.patch', entity: 'teacher_profile', entityId: ctx.tenantId, data: {} }, () => this.repricer.redateTenant(ctx.trx, ctx.tenantId));
        // An earlier day may already be here: the month's invoices come out now.
        this.invoices.soon(ctx.tenantId);
      }
      if (touches(payload as Patch, PROFILE_BILLING_FIELDS)) {
        await this.guarded(ctx, { trigger: 'profile.patch', entity: 'teacher_profile', entityId: ctx.tenantId, data: {} }, () =>
          this.repricer.repriceTenant(ctx.trx, ctx.tenantId, 'rules_changed', staff(ctx)),
        );
      }
    });
    this.commands.afterApply('attendance.mark', (ctx, payload) => this.onAttendance(ctx, 'attendance.mark', payload as AttendanceKey));
    this.commands.afterApply('attendance.clear', (ctx, payload) => this.onAttendance(ctx, 'attendance.clear', payload as AttendanceKey));
  }

  /** Per-session invoices follow attendance (Task 8), guarded like every money hook. */
  private async onAttendance(ctx: CommandContext, trigger: string, p: AttendanceKey): Promise<void> {
    const month = monthOf(p.date);
    await this.guarded(ctx, { trigger, entity: 'invoice', entityId: invoiceId(p.studentId, month), data: { studentId: p.studentId, month } }, () =>
      this.repricer.refreshSessions(ctx.trx, ctx.tenantId, p.studentId, month, staff(ctx)),
    );
  }

  private async guarded(ctx: CommandContext, skipped: SkippedRefresh, fn: () => Promise<unknown>): Promise<void> {
    await guardMoneyRefresh(ctx, this.logger, skipped, fn);
  }
}
