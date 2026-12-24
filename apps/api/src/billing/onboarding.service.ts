import { Inject, Injectable, Logger } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import type { DB } from '../db/schema';
import { USAGE_COUNTER, type UsageCounter } from './subscription.service';

export const MILESTONE_KEYS = ['group_created', 'students_added', 'attendance_taken', 'invoices_issued', 'family_code_shared', 'family_code_redeemed'] as const;
export type MilestoneKey = (typeof MILESTONE_KEYS)[number];

/** The five checklist items, in the spec's order (family_code_redeemed is not an item; it implies the last one). */
export const CHECKLIST_KEYS = ['group_created', 'students_added', 'attendance_taken', 'invoices_issued', 'family_code_shared'] as const;

/** Which checklist items [keys] stand for, in the checklist's order. A redeemed family code implies the code was shared. */
export const checklistReached = (keys: readonly string[]): (typeof CHECKLIST_KEYS)[number][] =>
  CHECKLIST_KEYS.filter((k) => keys.includes(k) || (k === 'family_code_shared' && keys.includes('family_code_redeemed')));

/** Active students needed before `students_added` is reached. */
export const STUDENTS_ADDED_THRESHOLD = 5;

/**
 * Server-tracked onboarding milestones. They are side effects of existing commands: they run
 * inside the command's savepoint (so a rejected command writes none) but a milestone failure
 * never fails the command (`reachSafe` isolates it in a nested savepoint and only logs).
 */
@Injectable()
export class OnboardingService {
  private readonly logger = new Logger(OnboardingService.name);

  constructor(@Inject(USAGE_COUNTER) private readonly counter: UsageCounter) {}

  /** True when newly reached; the original `reached_at` is never overwritten. */
  async reach(trx: Transaction<DB>, tenantId: string, key: MilestoneKey, now: Date): Promise<boolean> {
    const r = await trx
      .insertInto('onboarding_milestones')
      .values({ tenant_id: tenantId, key, reached_at: now })
      .onConflict((oc) => oc.columns(['tenant_id', 'key']).doNothing())
      .returning('key')
      .executeTakeFirst();
    return !!r;
  }

  /** `reach` that can never fail the caller: a nested savepoint is rolled back and the error logged. */
  async reachSafe(trx: Transaction<DB>, tenantId: string, key: MilestoneKey, now: Date = new Date()): Promise<boolean> {
    return this.safely(trx, tenantId, key, () => this.reach(trx, tenantId, key, now));
  }

  /** After any change that can add an active student: reaches `students_added` at >= 5 active students. */
  async studentsChanged(trx: Transaction<DB>, tenantId: string, now: Date = new Date()): Promise<void> {
    await this.safely(trx, tenantId, 'students_added', async () => {
      const done = await trx.selectFrom('onboarding_milestones').select('key').where('tenant_id', '=', tenantId).where('key', '=', 'students_added').executeTakeFirst();
      if (done) return false;
      const { students } = await this.counter.count(trx, tenantId);
      return students >= STUDENTS_ADDED_THRESHOLD ? this.reach(trx, tenantId, 'students_added', now) : false;
    });
  }

  async checklist(trx: Transaction<DB>, tenantId: string): Promise<{ key: string; reachedAt: string | null }[]> {
    const rows = await trx.selectFrom('onboarding_milestones').select(['key', 'reached_at']).where('tenant_id', '=', tenantId).execute();
    const at = new Map(rows.map((r) => [r.key, r.reached_at]));
    return CHECKLIST_KEYS.map((key) => {
      // A redeemed family code implies the code was shared.
      const d = key === 'family_code_shared' ? (at.get('family_code_shared') ?? at.get('family_code_redeemed') ?? null) : (at.get(key) ?? null);
      return { key, reachedAt: d ? new Date(d).toISOString() : null };
    });
  }

  private async safely(trx: Transaction<DB>, tenantId: string, key: string, fn: () => Promise<boolean>): Promise<boolean> {
    try {
      await sql`savepoint onboarding_milestone`.execute(trx);
    } catch (e) {
      this.logger.warn(`milestone ${key} (tenant ${tenantId}) skipped: ${(e as Error).message}`);
      return false;
    }
    try {
      const v = await fn();
      await sql`release savepoint onboarding_milestone`.execute(trx);
      return v;
    } catch (e) {
      this.logger.warn(`milestone ${key} (tenant ${tenantId}) failed, ignored: ${(e as Error).message}`);
      try {
        await sql`rollback to savepoint onboarding_milestone`.execute(trx);
        await sql`release savepoint onboarding_milestone`.execute(trx);
      } catch {
        /* connection is gone; the command's own transaction will surface it */
      }
      return false;
    }
  }
}
