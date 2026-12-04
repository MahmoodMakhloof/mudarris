import { Injectable } from '@nestjs/common';
import type { Transaction } from 'kysely';
import type { DB } from '../db/schema';
import { CommandRejection } from '../sync/commands/command.types';
import { copy } from '../notifications/copy';
import { NotificationService } from '../notifications/notification.service';
import { isOfflineCommand, PlanLimitError, PlanLimitsService } from './plan-limits.service';
import { cairoDay } from './subscription-machine';

/** Wraps a student-creating command: enforce the plan, flag an over-limit offline create, alert staff once a day. */
@Injectable()
export class StudentLimitGuard {
  constructor(
    private readonly limits: PlanLimitsService,
    private readonly notifications: NotificationService,
  ) {}

  /** Overridable in tests. */
  clock: () => Date = () => new Date();

  /** Call before inserting the student. Throws CommandRejection('plan_limit_reached' | 'subscription_suspended'). */
  async check(ctx: { trx: Transaction<DB>; tenantId: string; clientTs: Date }): Promise<{ overLimit: boolean }> {
    try {
      return await this.limits.assertCanCreate(ctx.trx, ctx.tenantId, 'student', { offline: isOfflineCommand(ctx.clientTs, this.clock()) });
    } catch (e) {
      if (e instanceof PlanLimitError) throw new CommandRejection(e.code, e.message);
      throw e;
    }
  }

  /** Call after the student row exists; no-op unless `overLimit`. Handlers never run on replay, so this is replay-safe. */
  async flag(ctx: { trx: Transaction<DB>; tenantId: string }, studentId: string, overLimit: boolean): Promise<void> {
    if (!overLimit) return;
    const now = this.clock();
    await ctx.trx.updateTable('students').set({ over_limit_at: now }).where('id', '=', studentId).execute();
    await this.notifications.enqueue(
      ctx.trx,
      ctx.tenantId,
      { recipient: 'staff', kind: 'plan_limit', rendered: copy.planLimit(), dedupeKey: `plan_limit|${cairoDay(now)}` },
      now,
    );
  }
}
