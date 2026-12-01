import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql, type Transaction } from 'kysely';
import { apiError } from '../common/api-error';
import { CLOCK, type Clock } from '../common/clock';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';
import type { FamilyContext } from './family-auth.guard';
import { assertFamilyMonth, zFamilyMonthQuery } from './family-query';
import { parseBody } from '../common/validate';
import { z } from 'zod';
import { lastDayOfMonth } from '../common/dates';
import { familyDays, type AttendanceStatus, type HomeworkStatus } from './views/sessions.view';
import { familyMoneyView, type FamilyMoneyView, type MoneyEventRow, type MoneyInvoiceRow } from './views/money.parent';
import { subscriptionOf, type FamilySubscriptionView } from './views/money.student';
import { displayStatus } from '../money/ledger';
import { familyStudentView } from './views/student.view';
import { familyTeacherView } from './views/teacher.view';
import { FAMILY_EXAMS_SOURCE, type FamilyExamsSource } from './exams.source';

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
    @Inject(FAMILY_EXAMS_SOURCE) private readonly exams: FamilyExamsSource,
  ) {}

  /** Exam results newest first, plus the last 10 graded percents (oldest first) for the trend chart. */
  examsList(f: FamilyContext, query: unknown) {
    const q = parseBody(
      z.object({ limit: z.coerce.number().int().min(1).max(50).default(20), before: z.string().datetime().optional() }).strict(),
      query,
    );
    return withTenant(this.db, f.tenantId, async (trx) => {
      const items = await this.exams.list(trx, f, { limit: q.limit, before: q.before });
      const recent = await this.exams.list(trx, f, { limit: 50 });
      const trend = recent
        .filter((e) => e.status === 'graded' && e.percent !== null)
        .slice(0, 10)
        .reverse()
        .map((e) => ({ examId: e.examId, percent: e.percent as number }));
      return { items, trend };
    });
  }

  examDetail(f: FamilyContext, examId: string) {
    return withTenant(this.db, f.tenantId, async (trx) => {
      const d = await this.exams.detail(trx, f, examId);
      if (!d) throw apiError(404, 'not_found', 'Exam not found');
      return d;
    });
  }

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

  /** Student summary with group and schedule; same for both scopes. */
  student(f: FamilyContext) {
    return withTenant(this.db, f.tenantId, async (trx) => {
      const s = await trx
        .selectFrom('students')
        .select(['id', 'name', 'status', 'group_id', 'is_private', 'private_schedule', sql<string | null>`to_char(join_date, 'YYYY-MM-DD')`.as('join_date')])
        .where('tenant_id', '=', f.tenantId)
        .where('id', '=', f.studentId)
        .where('deleted_at', 'is', null)
        .executeTakeFirst();
      if (!s) throw apiError(401, 'unauthorized', 'Invalid device token');
      const g = s.group_id
        ? ((await trx
            .selectFrom('groups')
            .select(['id', 'name', 'subject', 'stage', 'grade_year', 'is_online', 'schedule', 'status'])
            .where('tenant_id', '=', f.tenantId)
            .where('id', '=', s.group_id)
            .executeTakeFirst()) ?? null)
        : null;
      return familyStudentView(s, g);
    });
  }

  attendance(f: FamilyContext, query: unknown) {
    return this.days<AttendanceStatus>(f, 'attendance', query);
  }

  homework(f: FamilyContext, query: unknown) {
    return this.days<HomeworkStatus>(f, 'homework', query);
  }

  private days<S extends string>(f: FamilyContext, table: 'attendance' | 'homework', query: unknown) {
    const q = parseBody(zFamilyMonthQuery, query);
    return withTenant(this.db, f.tenantId, async (trx) => {
      const ctx = await this.tenantContext(trx, f);
      const month = q.month ?? ctx.currentMonth;
      assertFamilyMonth(month, ctx.currentMonth);
      const rows = await trx
        .selectFrom(table)
        .select(['group_id', 'status', 'notes', sql<string>`to_char(date, 'YYYY-MM-DD')`.as('date')])
        .where('tenant_id', '=', f.tenantId)
        .where('student_id', '=', f.studentId)
        .where('date', '>=', `${month}-01`)
        .where('date', '<=', lastDayOfMonth(month))
        .execute();
      return familyDays(rows as { date: string; group_id: string; status: S; notes: string | null }[], f.scope, month, ctx.today);
    });
  }

  /** Parent scope only: invoices, counted payments and credit. Student scope → 403 forbidden_scope. */
  money(f: FamilyContext, query: unknown): Promise<FamilyMoneyView> {
    if (f.scope !== 'parent') throw apiError(403, 'forbidden_scope', 'Not available for this access code');
    parseBody(z.object({}).strict(), query);
    return withTenant(this.db, f.tenantId, async (trx) => this.loadMoney(trx, f, await this.tenantContext(trx, f)));
  }

  /** Student-scope subscription state (no amounts). */
  subscription(f: FamilyContext): Promise<FamilySubscriptionView> {
    return withTenant(this.db, f.tenantId, async (trx) => this.loadSubscription(trx, f, await this.tenantContext(trx, f)));
  }

  /** The parent money view inside an open tenant transaction. Never call for student scope. */
  async loadMoney(trx: Transaction<DB>, f: FamilyContext, ctx: TenantReadContext): Promise<FamilyMoneyView> {
    if (f.scope !== 'parent') throw apiError(403, 'forbidden_scope', 'Not available for this access code');
    const invoices = await trx
      .selectFrom('invoices')
      .select(['id', 'month', 'status', 'mode', 'session_count', 'gross', 'discount', 'adjustments_total', 'net', 'collected', 'cancel_reason'])
      .select([
        sql<string>`to_char(due_on, 'YYYY-MM-DD')`.as('due_on'),
        sql<string>`to_char(due_on + ${ctx.graceDays}::int, 'YYYY-MM-DD')`.as('pay_by'),
      ])
      .where('tenant_id', '=', f.tenantId)
      .where('student_id', '=', f.studentId)
      .execute();
    // Counted = the ledger's client rule (kind payment/credit and effective_ts >= the invoice's
    // derived last_reopen_ts); refunds always count; reopens never. Compared in SQL at µs precision.
    const events = await trx
      .selectFrom('payment_events as pe')
      .leftJoin('invoices as i', (j) => j.onRef('i.id', '=', 'pe.invoice_id').onRef('i.tenant_id', '=', 'pe.tenant_id'))
      .select(['pe.id', 'pe.kind', 'pe.month', 'pe.amount', 'pe.method', 'pe.restores_event_id'])
      .select([
        sql<boolean>`case when pe.kind = 'refund' then true
                          when pe.kind in ('payment', 'credit') then pe.effective_ts >= coalesce(i.last_reopen_ts, '-infinity'::timestamptz)
                          else false end`.as('counted'),
        sql<string>`to_char((pe.effective_ts at time zone ${ctx.tz})::date, 'YYYY-MM-DD')`.as('paid_on'),
        sql<string>`to_char(pe.effective_ts at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US')`.as('ts'),
      ])
      .where('pe.tenant_id', '=', f.tenantId)
      .where('pe.student_id', '=', f.studentId)
      .execute();
    const credit = await trx
      .selectFrom('student_credits')
      .select('balance')
      .where('tenant_id', '=', f.tenantId)
      .where('student_id', '=', f.studentId)
      .executeTakeFirst();
    return familyMoneyView({
      today: ctx.today,
      currentMonth: ctx.currentMonth,
      graceDays: ctx.graceDays,
      creditBalance: credit?.balance ?? null,
      invoices: invoices as MoneyInvoiceRow[],
      events: events as MoneyEventRow[],
    });
  }

  /** Student subscription state inside an open tenant transaction: reads month, status and due date only, never an amount. */
  async loadSubscription(trx: Transaction<DB>, f: FamilyContext, ctx: TenantReadContext): Promise<FamilySubscriptionView> {
    const rows = await trx
      .selectFrom('invoices')
      .select(['month', 'status', sql<string>`to_char(due_on, 'YYYY-MM-DD')`.as('due_on')])
      .where('tenant_id', '=', f.tenantId)
      .where('student_id', '=', f.studentId)
      .execute();
    return subscriptionOf(
      rows.map((r) => ({ month: r.month, status: displayStatus(r.status, r.due_on, ctx.graceDays, ctx.today) })),
      ctx.currentMonth,
    );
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
