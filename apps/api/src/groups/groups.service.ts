import { Inject, Injectable } from '@nestjs/common';
import { Kysely, Selectable, Transaction } from 'kysely';
import { KYSELY } from '../db/kysely';
import type { DB, GroupsTable } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';

type GroupRow = Selectable<GroupsTable>;

export const GROUP_COLUMNS = [
  'id', 'name', 'subject', 'stage', 'grade_year', 'schedule', 'max_students', 'billing_mode', 'price_per_month',
  'price_per_session', 'sessions_per_payment', 'charge_absence', 'is_online', 'color', 'sort_order', 'status',
] as const;

/** The group as REST and the change feed carry it (money as decimal strings). */
export function groupView(r: Pick<GroupRow, (typeof GROUP_COLUMNS)[number]>) {
  return {
    id: r.id,
    name: r.name,
    subject: r.subject,
    stage: r.stage,
    gradeYear: r.grade_year,
    schedule: r.schedule,
    maxStudents: r.max_students,
    billingMode: r.billing_mode,
    pricePerMonth: r.price_per_month,
    pricePerSession: r.price_per_session,
    sessionsPerPayment: r.sessions_per_payment,
    chargeAbsence: r.charge_absence,
    isOnline: r.is_online,
    color: r.color,
    sortOrder: r.sort_order,
    status: r.status,
  };
}

@Injectable()
export class GroupsService {
  constructor(@Inject(KYSELY) private readonly db: Kysely<DB>) {}

  list(tenantId: string) {
    return withTenant(this.db, tenantId, async (trx) => {
      const rows = await trx
        .selectFrom('groups')
        .select(GROUP_COLUMNS)
        .where('status', '<>', 'deleted')
        .orderBy('sort_order')
        .orderBy('name')
        .execute();
      return rows.map(groupView);
    });
  }

  /** Feed loader: includes deleted groups (the feed carries status 'deleted'). */
  async load(trx: Transaction<DB>, ids: string[]): Promise<Map<string, object>> {
    const rows = await trx.selectFrom('groups').select(GROUP_COLUMNS).where('id', 'in', ids).execute();
    return new Map(rows.map((r) => [r.id, groupView(r)]));
  }
}
