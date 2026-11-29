import { Kysely, sql } from 'kysely';
import type { DB } from '../db/schema';
import type { AccessClaims } from './tokens';

export interface AccessUserRow {
  must_change_password: boolean;
  tenant_id: string | null;
  status: string | null;
  role: string | null;
  permissions: string[] | null;
}

/** One query: password flag + membership (memberships is RLS-forced, hence the definer function). */
export async function loadAccessUser(db: Kysely<DB>, userId: string): Promise<AccessUserRow | undefined> {
  const r = await sql<AccessUserRow>`
    select u.must_change_password, m.tenant_id, m.status, m.role, m.permissions
    from staff_users u
    left join lateral auth_membership_for_user(u.id) m on true
    where u.id = ${userId}::uuid`.execute(db);
  return r.rows[0];
}

/** The membership is active and belongs to the tenant the token claims. */
export function membershipMatchesClaims(user: AccessUserRow, claims: AccessClaims): boolean {
  return user.status === 'active' && user.tenant_id === claims.tid;
}
