import { Inject, Injectable, Logger } from '@nestjs/common';
import { Kysely, sql, Transaction } from 'kysely';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';
import { SYNC_NOTIFIER, type SyncNotifier } from './sync-notifier';

/**
 * Takes the tenant's seq-counter row lock and returns the current last_seq.
 * Must be the first statement of the transaction: taking the counter lock before
 * touching any entity row prevents deadlocks between transactions that update the
 * same rows in different orders (they serialise on the counter instead).
 */
export async function lockTenantSeq(trx: Transaction<DB>, tenantId: string): Promise<number> {
  const { rows } = await sql<{ last_seq: string }>`
    insert into tenant_sync_state as s (tenant_id, last_seq) values (${tenantId}, 0)
    on conflict (tenant_id) do update set last_seq = s.last_seq
    returning last_seq`.execute(trx);
  return Number(rows[0].last_seq);
}

/**
 * Runs tenant-scoped writes to synced tables.
 *
 * RULE: EVERY transaction that writes a synced table must go through
 * `SyncWriter.run` (or call `lockTenantSeq` as its first statement).
 *
 * Why: the feed trigger (record_sync_change) is an AFTER ROW trigger, so it runs at
 * the end of each statement, after that statement has already taken its row locks;
 * only then does it lock the tenant counter. A transaction that writes a synced row
 * without first locking the counter therefore holds an entity row lock while waiting
 * for the counter, while a SyncWriter transaction holds the counter and may wait for
 * that same row -> deadlock (40P01). This applies even to a single-row write.
 * Taking the counter lock first makes all writers of a tenant serialise on it.
 *
 * After commit, if the tenant's seq advanced, the notifier is told the new seq. A
 * notifier failure is logged and swallowed: the write is already committed.
 */
@Injectable()
export class SyncWriter {
  private readonly logger = new Logger(SyncWriter.name);

  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Inject(SYNC_NOTIFIER) private readonly notifier: SyncNotifier,
  ) {}

  async run<T>(tenantId: string, fn: (trx: Transaction<DB>) => Promise<T>): Promise<{ result: T; seq: number }> {
    const { result, before, after } = await withTenant(this.db, tenantId, async (trx) => {
      const before = await lockTenantSeq(trx, tenantId);
      const result = await fn(trx);
      const row = await trx
        .selectFrom('tenant_sync_state')
        .select('last_seq')
        .where('tenant_id', '=', tenantId)
        .executeTakeFirstOrThrow();
      return { result, before, after: Number(row.last_seq) };
    });
    if (after > before) {
      try {
        this.notifier.changed(tenantId, after);
      } catch (err) {
        this.logger.warn(`sync notifier failed for tenant ${tenantId} seq ${after}: ${(err as Error).message}`);
      }
    }
    return { result, seq: after };
  }
}
