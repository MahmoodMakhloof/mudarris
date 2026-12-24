import { Inject, Injectable } from '@nestjs/common';
import { Kysely, type Transaction } from 'kysely';
import { apiError } from '../common/api-error';
import { ConsentService, type ConsentState } from '../consent/consent.service';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';
import type { FamilyContext } from './family-auth.guard';
import { FamilyReadService } from './family-read.service';
import { FamilyService } from './family.service';

type Answer = { version: number; guardianName: string };

/** What a parent meets before (and without) the app: whose code he holds, and the consent. */
@Injectable()
export class FamilyWelcomeService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly family: FamilyService,
    private readonly reads: FamilyReadService,
    private readonly consent: ConsentService,
  ) {}

  async byCode(rawCode: unknown) {
    const hit = await this.family.lookUp(rawCode);
    return withTenant(this.db, hit.tenant_id, async (trx) => {
      const f: FamilyContext = { tenantId: hit.tenant_id, studentId: hit.student_id, scope: hit.scope, deviceId: '' };
      const t = await this.reads.loadTeacher(trx, f);
      return {
        scope: hit.scope,
        student: { name: await this.studentName(trx, hit.student_id) },
        teacher: { displayName: t.displayName, honorific: t.honorific, gender: t.gender, branding: t.branding },
        consent: hit.scope === 'parent' ? await this.consent.forGuardian(trx, hit.student_id) : null,
      };
    });
  }

  async giveByLink(rawCode: unknown, b: Answer): Promise<ConsentState> {
    const hit = await this.family.lookUp(rawCode);
    this.guardianOnly(hit.scope);
    return withTenant(this.db, hit.tenant_id, (trx) => this.consent.giveByGuardian(trx, { tenantId: hit.tenant_id, studentId: hit.student_id, source: 'link', ...b }));
  }

  /** `{consent: null}` when nobody is asked, and for a student's key. */
  consentOf(f: FamilyContext) {
    return withTenant(this.db, f.tenantId, async (trx) => ({ consent: f.scope === 'parent' ? await this.consent.forGuardian(trx, f.studentId) : null }));
  }

  giveInApp(f: FamilyContext, b: Answer): Promise<ConsentState> {
    this.guardianOnly(f.scope);
    return withTenant(this.db, f.tenantId, (trx) =>
      this.consent.giveByGuardian(trx, { tenantId: f.tenantId, studentId: f.studentId, source: 'family_app', actorId: f.deviceId, ...b }),
    );
  }

  private guardianOnly(scope: FamilyContext['scope']): void {
    if (scope !== 'parent') throw apiError(403, 'forbidden_scope', 'Only the guardian can consent');
  }

  private async studentName(trx: Transaction<DB>, id: string): Promise<string> {
    const s = await trx.selectFrom('students').select('name').where('id', '=', id).executeTakeFirst();
    if (!s) throw apiError(404, 'invalid_code', 'Invalid code');
    return s.name;
  }
}
