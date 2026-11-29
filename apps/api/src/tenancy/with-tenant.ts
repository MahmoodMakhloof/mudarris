import { Kysely, sql, Transaction } from 'kysely';
import { isUuid } from '../common/uuid';
import type { DB } from '../db/schema';


/**
 * Runs fn in a transaction whose RLS context is `tenantId`. The setting is
 * transaction-local (set_config(..., true)), so it can never leak to another
 * request on the same pooled connection.
 */
export async function withTenant<T>(
  db: Kysely<DB>,
  tenantId: string,
  fn: (trx: Transaction<DB>) => Promise<T>,
  opts: { isolation?: 'read committed' | 'repeatable read' } = {},
): Promise<T> {
  if (!isUuid(tenantId)) throw new Error(`withTenant: tenantId must be a uuid, got ${JSON.stringify(tenantId)}`);
  let builder = db.transaction();
  if (opts.isolation) builder = builder.setIsolationLevel(opts.isolation);
  return await builder.execute(async (trx) => {
    await sql`select set_config('app.tenant_id', ${tenantId}, true)`.execute(trx);
    return fn(trx);
  });
}
