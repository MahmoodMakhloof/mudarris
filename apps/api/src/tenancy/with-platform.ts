import { Kysely, sql, Transaction } from 'kysely';
import { isUuid } from '../common/uuid';
import type { DB } from '../db/schema';

/**
 * Runs fn in a transaction with the platform RLS bypass (`app.platform = 'on'`) for work that spans
 * tenants: the payment webhook, billing jobs and admin. The billing tables' policies admit it; the
 * app role still has no BYPASSRLS.
 *
 * SECURITY: server code only. It takes no request input and the flag must never be derived from
 * anything a client sent; callers decide on the strength of a verified webhook HMAC, a job, or an
 * authenticated admin. The setting is transaction-local, so it cannot leak across pooled connections.
 *
 * `tenantId` (server-resolved, never raw input) additionally sets `app.tenant_id` for writes that fire
 * the change-feed trigger (tenant_billing_summary): tenant_sync_state is still tenant-scoped.
 */
export async function withPlatform<T>(
  db: Kysely<DB>,
  fn: (trx: Transaction<DB>) => Promise<T>,
  opts: { tenantId?: string } = {},
): Promise<T> {
  if (opts.tenantId !== undefined && !isUuid(opts.tenantId)) {
    throw new Error(`withPlatform: tenantId must be a uuid, got ${JSON.stringify(opts.tenantId)}`);
  }
  return await db.transaction().execute(async (trx) => {
    await sql`select set_config('app.platform', 'on', true)`.execute(trx);
    if (opts.tenantId) await sql`select set_config('app.tenant_id', ${opts.tenantId}, true)`.execute(trx);
    return fn(trx);
  });
}
