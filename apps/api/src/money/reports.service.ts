import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql } from 'kysely';
import type { AccessClaims } from '../auth/tokens';
import { tenantTodaySql } from '../common/dates';
import { formatMoney, parseMoney } from '../common/money';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';

@Injectable()
export class ReportsService {
  constructor(@Inject(KYSELY) private readonly db: Kysely<DB>) {}

  /**
   * The month's money for the teacher home screen. All arithmetic in SQL numeric; the
   * identity expected = collected + outstanding holds because collected is capped at net
   * (the excess is student credit, reported in creditTotal).
   */
  async month(user: AccessClaims, month: string) {
    return withTenant(
      this.db,
      user.tid,
      async (trx) => {
        const profile = await trx.selectFrom('teacher_profiles').select(['timezone', 'grace_days']).where('tenant_id', '=', user.tid).executeTakeFirst();
        const tz = profile?.timezone ?? 'Africa/Cairo';
        const grace = profile?.grace_days ?? 0;
        const today = tenantTodaySql(tz);
        const overdue = sql<boolean>`(status in ('pending', 'partial') and ${today} > due_on + ${grace}::int)`;
        const live = sql<boolean>`status <> 'cancelled'`;

        const { rows } = await sql<Record<string, string>>`
          select
            coalesce(sum(net) filter (where ${live}), 0)::text as expected,
            coalesce(sum(least(collected, net)) filter (where ${live}), 0)::text as collected,
            coalesce(sum(greatest(0, net - collected)) filter (where ${live}), 0)::text as outstanding,
            coalesce(sum(greatest(0, net - collected)) filter (where ${overdue}), 0)::text as overdue_outstanding,
            count(*) filter (where ${live})::text as invoices,
            count(*) filter (where status = 'paid')::text as paid,
            count(*) filter (where status = 'partial' and not ${overdue})::text as partial,
            count(*) filter (where status = 'pending' and not ${overdue})::text as pending,
            count(*) filter (where ${overdue})::text as overdue,
            count(*) filter (where status = 'cancelled')::text as cancelled
          from invoices where tenant_id = ${user.tid} and month = ${month}`.execute(trx);
        const r = rows[0];
        const credit = await sql<{ total: string }>`
          select coalesce(sum(balance) filter (where balance > 0), 0)::text as total
          from student_credits where tenant_id = ${user.tid}`.execute(trx);

        const money = (v: string) => formatMoney(parseMoney(v));
        return {
          month,
          expected: money(r.expected),
          collected: money(r.collected),
          outstanding: money(r.outstanding),
          overdueOutstanding: money(r.overdue_outstanding),
          creditTotal: money(credit.rows[0].total),
          counts: {
            invoices: Number(r.invoices),
            paid: Number(r.paid),
            partial: Number(r.partial),
            pending: Number(r.pending),
            overdue: Number(r.overdue),
            cancelled: Number(r.cancelled),
          },
        };
      },
    );
  }
}
