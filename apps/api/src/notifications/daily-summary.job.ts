import { Inject, Injectable, Logger } from '@nestjs/common';
import { Kysely, sql, type Transaction } from 'kysely';
import { monthOf } from '../common/dates';
import { formatMoney, parseMoney } from '../common/money';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';
import { copy, HOMEWORK_LABEL, type TeacherVoice } from './copy';
import { EXAM_RESULTS_SOURCE, type ExamResultsSource } from './exam-results.source';
import { NotificationService, type QuietProfile } from './notification.service';

export interface DailySummaryHooks {
  /** Called after each student's summaries are enqueued, with the tenant's running count (test hook: may throw). */
  onStudent?: (tenantId: string, n: number) => void;
}

export interface DailySummaryResult {
  tenants: number;
  /** Notifications written (dedupe hits are not counted). */
  sent: number;
  failed: string[];
}

type Attendance = 'present' | 'late' | 'absent';
/** Several groups on one day: the summary shows the most important status (an absence is never hidden). */
const ATTENDANCE_RANK: Record<Attendance, number> = { absent: 3, late: 2, present: 1 };

/**
 * The daily family summary. For every tenant (whatever its status) whose profile has
 * `daily_summary_enabled`, once the tenant-local hour at `now` is ≥ `daily_summary_hour`, it writes
 * one `parent` and one `student` summary for tenant-local *today* to every active student with
 * attendance, homework or a newly family-visible exam result today. "Today" is computed from `now`
 * in Postgres with the IANA zone (DST-correct), so a day is only ever sent until local midnight and
 * a missed day is never sent late.
 *
 * Idempotent and safe to run concurrently (in or across processes): the dedupe key
 * `daily_summary|<audience>|<studentId>|<date>` is unique per tenant and written ON CONFLICT DO
 * NOTHING. Notification tables are not synced, so each tenant runs in its own plain withTenant
 * transaction; a tenant that throws is rolled back as a whole and reported in `failed`, and the
 * run moves on. Money: dues lines go to the parent row only (amounts via formatMoney); the student
 * row never carries an amount (containsMoney false).
 */
@Injectable()
export class DailySummaryJob {
  private readonly logger = new Logger(DailySummaryJob.name);

  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly notifications: NotificationService,
    @Inject(EXAM_RESULTS_SOURCE) private readonly exams: ExamResultsSource,
  ) {}

  async runOnce(now: Date, hooks: DailySummaryHooks = {}): Promise<DailySummaryResult> {
    // `tenants` has no RLS; the app role may read it outside a tenant context.
    const tenants = await this.db.selectFrom('tenants').select('id').orderBy('id').execute();
    let sent = 0;
    const failed: string[] = [];
    for (const { id: tenantId } of tenants) {
      try {
        sent += await withTenant(this.db, tenantId, (trx) => this.runTenant(trx, tenantId, now, hooks));
      } catch (err) {
        failed.push(tenantId);
        this.logger.error(`daily summary failed for tenant ${tenantId}: ${(err as Error).message}`, (err as Error).stack);
      }
    }
    return { tenants: tenants.length, sent, failed };
  }

  private async runTenant(trx: Transaction<DB>, tenantId: string, now: Date, hooks: DailySummaryHooks): Promise<number> {
    const p = await trx
      .selectFrom('teacher_profiles')
      .select(['honorific', 'gender', 'display_name', 'timezone', 'quiet_hours_start', 'quiet_hours_end', 'daily_summary_enabled', 'daily_summary_hour'])
      .where('tenant_id', '=', tenantId)
      .executeTakeFirst();
    if (!p || !p.daily_summary_enabled) return 0;

    const { rows } = await sql<{ today: string; hour: number }>`
      select to_char(${now}::timestamptz at time zone ${p.timezone}, 'YYYY-MM-DD') as today,
             extract(hour from ${now}::timestamptz at time zone ${p.timezone})::int as hour`.execute(trx);
    const { today, hour } = rows[0];
    if (hour < p.daily_summary_hour) return 0;

    const students = await trx
      .selectFrom('students')
      .select(['id', 'name', 'group_id'])
      .where('deleted_at', 'is', null)
      .where('status', '=', 'active')
      .orderBy('id')
      .execute();
    if (students.length === 0) return 0;
    const allIds = students.map((s) => s.id);

    const attendance = new Map<string, Attendance>();
    for (const a of await this.dayRows(trx, 'attendance', allIds, today)) {
      const status = a.status as Attendance;
      const prev = attendance.get(a.student_id);
      if (!prev || ATTENDANCE_RANK[status] > ATTENDANCE_RANK[prev]) attendance.set(a.student_id, status);
    }
    const homework = new Map<string, string[]>();
    for (const h of await this.dayRows(trx, 'homework', allIds, today)) {
      const label = HOMEWORK_LABEL[h.status as keyof typeof HOMEWORK_LABEL];
      const list = homework.get(h.student_id) ?? [];
      if (!list.includes(label)) list.push(label);
      homework.set(h.student_id, list);
    }
    const results = await this.exams.forDay(trx, allIds, today, p.timezone);
    const classes = new Map(
      (await trx.selectFrom('class_days').select(['group_id', 'topic', 'homework']).where('date', '=', today).execute()).map((c) => [c.group_id, c]),
    );

    const active = students.filter((s) => attendance.has(s.id) || homework.has(s.id) || (results.get(s.id)?.length ?? 0) > 0);
    if (active.length === 0) return 0;
    const dues = await this.dues(
      trx,
      active.map((s) => s.id),
      monthOf(today),
    );

    const voice: TeacherVoice = { honorific: p.honorific, gender: p.gender, displayName: p.display_name };
    const quiet: QuietProfile = { timezone: p.timezone, quietStart: p.quiet_hours_start, quietEnd: p.quiet_hours_end };
    let written = 0;
    let n = 0;
    for (const s of active) {
      for (const audience of ['parent', 'student'] as const) {
        const rendered = copy.dailySummary(voice, {
          student: s.name,
          date: today,
          audience,
          attendance: attendance.get(s.id) ?? null,
          homework: homework.get(s.id) ?? [],
          // Only who had the class is told what was in it.
          topic: attendance.has(s.id) || homework.has(s.id) ? (classes.get(s.group_id ?? '')?.topic ?? null) : null,
          homeworkText: attendance.has(s.id) || homework.has(s.id) ? (classes.get(s.group_id ?? '')?.homework ?? null) : null,
          results: results.get(s.id) ?? [],
          dues: audience === 'parent' ? (dues.get(s.id) ?? []) : [],
        });
        const r = await this.notifications.enqueue(
          trx,
          tenantId,
          {
            recipient: 'family',
            kind: 'daily_summary',
            studentId: s.id,
            audience,
            rendered,
            data: { studentId: s.id, date: today },
            dedupeKey: `daily_summary|${audience}|${s.id}|${today}`,
          },
          now,
          quiet,
        );
        if (r) written++;
      }
      n++;
      hooks.onStudent?.(tenantId, n);
    }
    return written;
  }

  /** Attendance or homework rows of `studentIds` on `date` (stable order: student, group). */
  private dayRows(trx: Transaction<DB>, table: 'attendance' | 'homework', studentIds: string[], date: string) {
    return trx
      .selectFrom(table)
      .select(['student_id', 'status'])
      .where(sql<boolean>`student_id = any(${studentIds}::uuid[])`)
      .where('date', '=', date)
      .orderBy('student_id')
      .orderBy('group_id')
      .execute();
  }

  /** Open dues (pending/partial invoices up to `month`) per student, oldest month first; remaining = net − collected. */
  private async dues(trx: Transaction<DB>, studentIds: string[], month: string): Promise<Map<string, { month: string; remaining: string }[]>> {
    const rows = await trx
      .selectFrom('invoices')
      .select(['student_id', 'month', 'net', 'collected'])
      .where(sql<boolean>`student_id = any(${studentIds}::uuid[])`)
      .where('status', 'in', ['pending', 'partial'])
      .where('month', '<=', month)
      .orderBy('student_id')
      .orderBy('month')
      .execute();
    const out = new Map<string, { month: string; remaining: string }[]>();
    for (const r of rows) {
      const list = out.get(r.student_id) ?? [];
      list.push({ month: r.month, remaining: formatMoney(parseMoney(r.net) - parseMoney(r.collected)) });
      out.set(r.student_id, list);
    }
    return out;
  }
}
