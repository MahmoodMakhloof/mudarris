import { Kysely, sql } from 'kysely';
import type { DB } from './schema';

/**
 * Refuses to run as a role that bypasses RLS. Only escape hatch:
 * NODE_ENV=test together with ALLOW_PRIVILEGED_DB=1.
 */
export async function assertSafeDbRole(
  db: Kysely<DB>,
  env: Record<string, string | undefined> = process.env,
): Promise<void> {
  if (env.NODE_ENV === 'test' && env.ALLOW_PRIVILEGED_DB === '1') return;
  const { rows } = await sql<{ rolname: string; rolsuper: boolean; rolbypassrls: boolean }>`
    select rolname, rolsuper, rolbypassrls from pg_roles where rolname = current_user
  `.execute(db);
  const role = rows[0];
  if (!role) throw new Error('Cannot determine the current database role');
  if (role.rolsuper || role.rolbypassrls) {
    throw new Error(
      `Refusing to start: database role "${role.rolname}" is superuser or has BYPASSRLS; DATABASE_URL must use mudarris_app`,
    );
  }
}
