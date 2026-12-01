import { createHash } from 'node:crypto';
import { CanActivate, ExecutionContext, Inject, Injectable } from '@nestjs/common';
import { Kysely, sql } from 'kysely';
import type { AccessScope } from '../common/access-scope';
import { apiError } from '../common/api-error';
import { KYSELY } from '../db/kysely';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';
import { ipBucket } from '../registrations/ip-bucket';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';

export interface FamilyContext {
  tenantId: string;
  studentId: string;
  scope: AccessScope;
  deviceId: string;
}

/** Family reads are allowed for every tenant status (suspended is read-only, data kept). Phase 6 flips it here. */
export function familyReadsAllowed(status: 'trial' | 'active' | 'past_due' | 'suspended'): boolean {
  void status;
  return true;
}

const INVALID = 'Invalid device token';
const BAD_TOKEN_LIMIT = 30;

/** `Authorization: Family <deviceToken>` for @Public family routes. Never accepts staff JWTs. */
@Injectable()
export class FamilyAuthGuard implements CanActivate {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly limiter: RateLimiter,
  ) {}

  /** Counts a failed lookup against the caller's IP; over the limit it is 429 instead of 401. */
  private async reject(ip: string | undefined): Promise<never> {
    if (await this.limiter.hit(`family:badtoken:ip:${ipBucket(ip ?? 'unknown')}`, BAD_TOKEN_LIMIT, 60_000)) throw rateLimited('Too many attempts');
    throw apiError(401, 'unauthorized', INVALID);
  }

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<{ headers: Record<string, string | undefined>; ip?: string; family?: FamilyContext }>();
    const header = req.headers.authorization;
    const token = header?.startsWith('Family ') ? header.slice(7).trim() : undefined;
    if (!token) return this.reject(req.ip);
    const hash = createHash('sha256').update(token).digest();
    const r = await sql<{ device_id: string; tenant_id: string; student_id: string; scope: AccessScope }>`
      select * from family_device_lookup(${hash})`.execute(this.db);
    const d = r.rows[0];
    if (!d) return this.reject(req.ip);
    // Student must still exist and be live (defence in depth beyond code deactivation); at most one touch per device per hour.
    const live = await withTenant(this.db, d.tenant_id, async (trx) => {
      const s = await trx
        .selectFrom('students')
        .select('deleted_at')
        .where('id', '=', d.student_id)
        .where('tenant_id', '=', d.tenant_id)
        .executeTakeFirst();
      if (!s || s.deleted_at !== null) return false;
      await trx
        .updateTable('family_devices')
        .set({ last_seen_at: new Date() })
        .where('id', '=', d.device_id)
        .where((eb) => eb.or([eb('last_seen_at', 'is', null), eb('last_seen_at', '<', sql<Date>`now() - interval '1 hour'`)]))
        .execute();
      return true;
    });
    if (!live) return this.reject(req.ip);
    req.family = { tenantId: d.tenant_id, studentId: d.student_id, scope: d.scope, deviceId: d.device_id };
    return true;
  }
}
