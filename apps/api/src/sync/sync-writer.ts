import { Inject, Injectable } from '@nestjs/common';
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
 * RULE: any transaction that may write two or more synced rows must go through
 * `SyncWriter.run`. The feed triggers lock the tenant counter on the first synced
 * write; without taking that lock up front, two transactions touching the same rows
 * in different orders can deadlock (40P01).
 *
 * After commit, if the tenant's seq advanced, the notifier is told the new seq.
 */
@Injectable()
export class SyncWriter {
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
    if (after > before) this.notifier.changed(tenantId, after);
    return { result, seq: after };
  }
}
