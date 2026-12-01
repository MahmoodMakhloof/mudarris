import { Inject, Injectable } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { apiError } from '../common/api-error';
import { CLOCK, type Clock } from '../common/clock';
import type { DB } from '../db/schema';
import type { FamilyContext } from './family-auth.guard';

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
  constructor(@Inject(CLOCK) private readonly clock: Clock) {}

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
