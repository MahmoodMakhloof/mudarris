import { createHash } from 'node:crypto';
import { CanActivate, ExecutionContext, Inject, Injectable } from '@nestjs/common';
import { Kysely, sql } from 'kysely';
import type { AccessScope } from '../common/access-scope';
import { apiError } from '../common/api-error';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';

export interface FamilyContext {
  tenantId: string;
  studentId: string;
  scope: AccessScope;
  deviceId: string;
}

/** `Authorization: Family <deviceToken>` for @Public family routes. Never accepts staff JWTs. */
@Injectable()
export class FamilyAuthGuard implements CanActivate {
  constructor(@Inject(KYSELY) private readonly db: Kysely<DB>) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<{ headers: Record<string, string | undefined>; family?: FamilyContext }>();
    const header = req.headers.authorization;
    const token = header?.startsWith('Family ') ? header.slice(7).trim() : undefined;
    if (!token) throw apiError(401, 'unauthorized', 'Missing device token');
    const hash = createHash('sha256').update(token).digest();
    const r = await sql<{ device_id: string; tenant_id: string; student_id: string; scope: AccessScope }>`
      select * from family_device_lookup(${hash})`.execute(this.db);
    const d = r.rows[0];
    if (!d) throw apiError(401, 'unauthorized', 'Invalid device token');
    // At most one write per device per hour.
    await withTenant(this.db, d.tenant_id, (trx) =>
      trx
        .updateTable('family_devices')
        .set({ last_seen_at: new Date() })
        .where('id', '=', d.device_id)
        .where((eb) => eb.or([eb('last_seen_at', 'is', null), eb('last_seen_at', '<', sql<Date>`now() - interval '1 hour'`)]))
        .execute(),
    );
    req.family = { tenantId: d.tenant_id, studentId: d.student_id, scope: d.scope, deviceId: d.device_id };
    return true;
  }
}
