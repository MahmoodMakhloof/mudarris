import { Logger } from '@nestjs/common';
import { Kysely, PostgresDialect } from 'kysely';
import { Pool } from 'pg';
import type { DB } from './schema';

export const KYSELY = Symbol('KYSELY');

/**
 * `max` = pool size (DATABASE_POOL_MAX); undefined keeps the pg default. A connection that breaks while it waits in the pool (the
 * database restarts, the network drops) is thrown away and the next query opens another. Somebody has to listen for it, or Node
 * ends the whole process over a connection nobody was using.
 */
export function createKysely(connectionString: string, max?: number): Kysely<DB> {
  const pool = new Pool({ connectionString, ...(max ? { max } : {}) });
  pool.on('error', (e) => new Logger('Database').warn(`a waiting connection broke: ${e.message}`));
  return new Kysely<DB>({ dialect: new PostgresDialect({ pool }) });
}
