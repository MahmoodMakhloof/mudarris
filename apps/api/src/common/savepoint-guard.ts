import type { Logger } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import type { DB } from '../db/schema';

/**
 * Runs `fn` in its own nested savepoint and swallows ANY error: the savepoint is rolled back (nothing of
 * `fn` stays, and an aborted transaction is usable again), the error is logged and the caller goes on.
 * For best-effort side effects that must never reject or retry the change that caused them. A failure of
 * the enclosing transaction still rolls `fn`'s writes back with it. `savepoint` must be a fixed identifier;
 * nested guards need distinct names.
 */
export async function guardSavepoint(trx: Transaction<DB>, logger: Logger, savepoint: string, what: string, fn: () => Promise<void>): Promise<void> {
  if (!/^[a-z_]+$/.test(savepoint)) throw new Error(`invalid savepoint name: ${savepoint}`);
  await sql.raw(`savepoint ${savepoint}`).execute(trx);
  try {
    await fn();
    await sql.raw(`release savepoint ${savepoint}`).execute(trx);
  } catch (err) {
    await sql.raw(`rollback to savepoint ${savepoint}`).execute(trx);
    await sql.raw(`release savepoint ${savepoint}`).execute(trx);
    logger.error(`${what}: side effect skipped: ${err instanceof Error ? (err.stack ?? err.message) : String(err)}`);
  }
}
