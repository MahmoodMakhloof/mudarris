import { createHash, randomBytes } from 'node:crypto';
import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql } from 'kysely';
import { hmacCode, normalizeCode } from '../access-codes/codes';
import { AuditService } from '../audit/audit.service';
import type { AccessScope } from '../common/access-scope';
import { apiError } from '../common/api-error';
import { newId } from '../common/ids';
import { ENV, Env } from '../config/env.module';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { OnboardingService } from '../billing/onboarding.service';
import { withTenant } from '../tenancy/with-tenant';
import type { FamilyContext } from './family-auth.guard';

@Injectable()
export class FamilyService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Inject(ENV) private readonly env: Env,
    private readonly audit: AuditService,
    private readonly onboarding: OnboardingService,
  ) {}

  /** Whose code this is. Anything that is not a live code is the same 404. */
  async lookUp(rawCode: unknown) {
    const invalid = () => apiError(404, 'invalid_code', 'Invalid code');
    const code = typeof rawCode === 'string' ? normalizeCode(rawCode) : null;
    if (!code) throw invalid();
    const r = await sql<{ access_code_id: string; tenant_id: string; student_id: string; scope: AccessScope }>`
      select * from redeem_lookup(${hmacCode(code, this.env.CODE_PEPPER)})`.execute(this.db);
    const hit = r.rows[0];
    if (!hit) throw invalid();
    return hit;
  }

  async redeem(rawCode: unknown, deviceName: string | null) {
    const hit = await this.lookUp(rawCode);
    const token = randomBytes(32).toString('base64url');
    const deviceId = newId();
    return withTenant(this.db, hit.tenant_id, async (trx) => {
      await trx
        .insertInto('family_devices')
        .values({
          id: deviceId,
          tenant_id: hit.tenant_id,
          access_code_id: hit.access_code_id,
          token_hash: createHash('sha256').update(token).digest(),
          device_name: deviceName,
        })
        .execute();
      await this.audit.record(trx, {
        tenantId: hit.tenant_id,
        actorType: 'family',
        actorId: deviceId,
        action: 'family_device.redeemed',
        entity: 'student',
        entityId: hit.student_id,
        data: { scope: hit.scope, device_name: deviceName },
      });
      await this.onboarding.reachSafe(trx, hit.tenant_id, 'family_code_redeemed');
      const view = await this.profile(trx, hit.tenant_id, hit.student_id, hit.scope);
      return { deviceToken: token, ...view };
    });
  }

  me(f: FamilyContext) {
    return withTenant(this.db, f.tenantId, (trx) => this.profile(trx, f.tenantId, f.studentId, f.scope));
  }

  private async profile(trx: Kysely<DB>, tenantId: string, studentId: string, scope: AccessScope) {
    const s = await trx.selectFrom('students').select(['id', 'name']).where('id', '=', studentId).where('tenant_id', '=', tenantId).executeTakeFirst();
    const t = await trx.selectFrom('tenants').select(['id', 'display_name']).where('id', '=', tenantId).executeTakeFirst();
    if (!s || !t) throw apiError(401, 'unauthorized', 'Invalid device token');
    return { scope, student: { id: s.id, name: s.name }, tenant: { id: t.id, displayName: t.display_name } };
  }
}
