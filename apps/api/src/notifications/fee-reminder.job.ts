import { Inject, Injectable, Logger } from '@nestjs/common';
import { Kysely, sql, type Transaction } from 'kysely';
import { formatMoney, parseMoney } from '../common/money';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';
import { copy, type TeacherVoice } from './copy';
import type { DailySummaryResult } from './daily-summary.job';
import { NotificationService } from './notification.service';

/** Tenant-local hour from which the day's reminders are written: after school and work, long before the night. */
export const FEE_REMINDER_HOUR = 17;
/** The first one comes this many days before the last day of the month; on the day itself for who collects at the month's start. */
export const DAYS_BEFORE_DUE = 2;
/** Then one on the day a month becomes overdue, and one a week after it, this many in all. */
export const LATE_REMINDERS = 4;

/**
 * Reminds parents of unpaid fees for every teacher who turned it on (`feeReminders`): once when the month is due, and weekly
 * once it is overdue, a few times and no more. One message a student a day, with everything that is owed by then. Never to a
 * student device, never about a student who is not active, and never when his credit covers it.
 *
 * Idempotent and safe to run concurrently, as the daily summary: the dedupe key is `fees_due|<studentId>|<date>`, each tenant
 * runs in its own transaction, and a day that was missed is not sent late (the next weekly one comes).
 */
@Injectable()
export class FeeReminderJob {
  private readonly logger = new Logger(FeeReminderJob.name);

  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly notifications: NotificationService,
  ) {}

  async runOnce(now: Date): Promise<DailySummaryResult> {
    const tenants = await this.db.selectFrom('tenants').select('id').orderBy('id').execute();
    let sent = 0;
    const failed: string[] = [];
    for (const { id: tenantId } of tenants) {
      try {
        sent += await withTenant(this.db, tenantId, (trx) => this.runTenant(trx, tenantId, now));
      } catch (err) {
        failed.push(tenantId);
        this.logger.error(`fee reminders failed for tenant ${tenantId}: ${(err as Error).message}`, (err as Error).stack);
      }
    }
    return { tenants: tenants.length, sent, failed };
  }

  private async runTenant(trx: Transaction<DB>, tenantId: string, now: Date): Promise<number> {
    const p = await trx
      .selectFrom('teacher_profiles')
      .select(['honorific', 'gender', 'display_name', 'timezone', 'quiet_hours_start', 'quiet_hours_end', 'fee_reminders', 'grace_days', 'pay_wallet', 'pay_instapay'])
      .where('tenant_id', '=', tenantId)
      .executeTakeFirst();
    if (!p?.fee_reminders) return 0;
    const { rows } = await sql<{ today: string; hour: number }>`
      select to_char(${now}::timestamptz at time zone ${p.timezone}, 'YYYY-MM-DD') as today,
             extract(hour from ${now}::timestamptz at time zone ${p.timezone})::int as hour`.execute(trx);
    const { today, hour } = rows[0];
    if (hour < FEE_REMINDER_HOUR) return 0;

    const voice: TeacherVoice = { honorific: p.honorific, gender: p.gender, displayName: p.display_name };
    const quiet = { timezone: p.timezone, quietStart: p.quiet_hours_start, quietEnd: p.quiet_hours_end };
    let written = 0;
    for (const s of await this.owing(trx, tenantId, today, p.grace_days)) {
      const r = await this.notifications.enqueue(
        trx,
        tenantId,
        {
          recipient: 'family',
          kind: 'fees_due',
          studentId: s.id,
          audience: 'parent',
          rendered: copy.feesDue(voice, { student: s.name, months: s.months, remaining: formatMoney(parseMoney(s.remaining)), payBy: s.pay_by, wallet: p.pay_wallet, instapay: p.pay_instapay }),
          data: { studentId: s.id, month: s.months[s.months.length - 1] },
          dedupeKey: `fees_due|${s.id}|${today}`,
        },
        now,
        quiet,
      );
      if (r) written++;
    }
    return written;
  }

  /** Who is reminded today, with all they owe by today. `pay_by` is null once the oldest month is late. */
  private async owing(trx: Transaction<DB>, tenantId: string, today: string, graceDays: number) {
    const day = sql`${today}::date`;
    const lateSince = sql`(i.due_on + ${graceDays}::int + 1)`;
    // An early due day is the day the invoices come out: there was nothing to remind of before it.
    const monthEnd = sql`(date_trunc('month', i.due_on) + interval '1 month' - interval '1 day')::date`;
    const first = sql`(i.due_on - case when i.due_on = ${monthEnd} then ${DAYS_BEFORE_DUE}::int else 0 end)`;
    const r = await sql<{ id: string; name: string; months: string[]; remaining: string; pay_by: string | null }>`
      select s.id, s.name,
             array_agg(i.month order by i.month) as months,
             sum(i.net - i.collected)::text as remaining,
             case when bool_or(${day} >= ${lateSince}) then null else to_char(min(i.due_on) + ${graceDays}::int, 'YYYY-MM-DD') end as pay_by
      from invoices i
      join students s on s.id = i.student_id and s.tenant_id = i.tenant_id
      left join student_credits c on c.student_id = s.id and c.tenant_id = s.tenant_id
      where i.tenant_id = ${tenantId}
        and i.status in ('pending', 'partial')
        and i.net > i.collected
        and ${first} <= ${day}
        and s.deleted_at is null and s.status = 'active'
        -- Written by an earlier run of the day (the dedupe key would only say so one student at a time).
        and not exists (select 1 from notifications n where n.tenant_id = s.tenant_id and n.dedupe_key = 'fees_due|' || s.id || '|' || ${today})
      group by s.id, s.name
      having bool_or(
               ${first} = ${day}
               or (${day} >= ${lateSince} and (${day} - ${lateSince}) % 7 = 0 and (${day} - ${lateSince}) / 7 < ${LATE_REMINDERS}::int)
             )
         and sum(i.net - i.collected) > coalesce(max(c.balance), 0)
      order by s.id`.execute(trx);
    return r.rows;
  }
}
