import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql, type Transaction } from 'kysely';
import { apiError } from '../common/api-error';
import { CLOCK, type Clock } from '../common/clock';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';
import type { FamilyContext } from './family-auth.guard';
import { familyTeacherView } from './views/teacher.view';

export interface TenantReadContext {
  tz: string;
  graceDays: number;
  /** Tenant-local calendar date, YYYY-MM-DD. */
  today: string;
  /** Tenant-local calendar month, YYYY-MM. */
  currentMonth: string;
  now: Date;
}

@Injectable()
export class FamilyReadService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Inject(CLOCK) private readonly clock: Clock,
  ) {}

  /** Teacher branding; identical for both scopes. */
  teacher(f: FamilyContext) {
    return withTenant(this.db, f.tenantId, async (trx) => {
      const p = await trx.selectFrom('teacher_profiles').selectAll().where('tenant_id', '=', f.tenantId).executeTakeFirst();
      if (!p) throw apiError(401, 'unauthorized', 'Invalid device token');
      const t = await trx.selectFrom('tenants').select('slug').where('id', '=', f.tenantId).executeTakeFirst();
      const links = await trx
        .selectFrom('teacher_links')
        .select(['platform', 'url'])
        .where('tenant_id', '=', f.tenantId)
        .orderBy('sort_order')
        .orderBy('platform')
        .execute();
      return familyTeacherView(p, t?.slug ?? null, links);
    });
  }

  /** One query: profile tz + grace days and the tenant's today/month at the CLOCK instant. Missing profile fails closed (401). */
  async tenantContext(trx: Transaction<DB>, f: FamilyContext): Promise<TenantReadContext> {
    const now = new Date(this.clock());
    const r = await sql<{ tz: string; grace: number; today: string; month: string }>`
      select timezone as tz, grace_days as grace,
             to_char((${now}::timestamptz at time zone timezone)::date, 'YYYY-MM-DD') as today,
             to_char((${now}::timestamptz at time zone timezone)::date, 'YYYY-MM') as month
      from teacher_profiles where tenant_id = ${f.tenantId}`.execute(trx);
    const p = r.rows[0];
    if (!p) throw apiError(401, 'unauthorized', 'Invalid device token');
    return { tz: p.tz, graceDays: p.grace, today: p.today, currentMonth: p.month, now };
  }
}
