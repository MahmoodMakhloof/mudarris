import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql } from 'kysely';
import { AuditService } from '../audit/audit.service';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';

const BATCH = 5000;
const DAY_MS = 86_400_000;

export interface RetentionResult {
  syncCommands: number;
  notifications: number;
  resetTokens: number;
}

/**
 * Prunes sync_commands (90 d), notifications (180 d, deliveries cascade) and expired password reset
 * tokens (1 d past expiry). The two definer functions enforce the floors themselves and each call is a
 * bounded batch (5000 here), so locks stay short; the loop stops at the first short batch. The change
 * feed (sync_changes) is never touched. Safe to run concurrently from several processes.
 */
@Injectable()
export class RetentionJob {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly audit: AuditService,
  ) {}

  async runOnce(now: Date): Promise<RetentionResult> {
    const syncCommands = await this.drain('prune_sync_commands', new Date(now.getTime() - 90 * DAY_MS));
    const notifications = await this.drain('prune_notifications', new Date(now.getTime() - 180 * DAY_MS));
    const resetTokens = await this.pruneResetTokens(now);
    const result = { syncCommands, notifications, resetTokens };
    if (syncCommands + notifications + resetTokens > 0) {
      await this.audit.record(this.db, { tenantId: null, actorType: 'system', actorId: null, action: 'retention.pruned', entity: 'retention', data: result });
    }
    return result;
  }

  private async drain(fn: 'prune_sync_commands' | 'prune_notifications', before: Date): Promise<number> {
    let total = 0;
    for (;;) {
      const { rows } = await sql<{ n: number }>`select ${sql.raw(fn)}(${before.toISOString()}::timestamptz, ${BATCH}) as n`.execute(this.db);
      const n = Number(rows[0]?.n ?? 0);
      total += n;
      if (n < BATCH) return total;
    }
  }

  private async pruneResetTokens(now: Date): Promise<number> {
    const cutoff = new Date(now.getTime() - DAY_MS);
    const r = await this.db.deleteFrom('password_reset_tokens').where('expires_at', '<', cutoff).executeTakeFirst();
    return Number(r.numDeletedRows);
  }
}
