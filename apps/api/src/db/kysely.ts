import { Kysely, PostgresDialect } from 'kysely';
import { Pool } from 'pg';
import type { DB } from './schema';

export const KYSELY = Symbol('KYSELY');

/** `max` = pool size (DATABASE_POOL_MAX); undefined keeps the pg default. */
export function createKysely(connectionString: string, max?: number): Kysely<DB> {
  return new Kysely<DB>({ dialect: new PostgresDialect({ pool: new Pool({ connectionString, ...(max ? { max } : {}) }) }) });
}
