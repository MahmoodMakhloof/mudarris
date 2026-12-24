import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql, type Transaction } from 'kysely';
import { apiError } from '../common/api-error';
import { CLOCK, type Clock } from '../common/clock';
import { KYSELY } from '../db/kysely';
import { ENV, type Env } from '../config/env.module';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';
import type { FamilyContext } from './family-auth.guard';
import { assertFamilyMonth, zFamilyMonthQuery } from './family-query';
import { parseBody } from '../common/validate';
import { z } from 'zod';
import { addDays, lastDayOfMonth } from '../common/dates';
import { classDaysOf, classLogsOf } from '../sessions/class-days';
import { familyClassChange, familyClassesView, type FamilyClassesView } from './views/classes.view';
import {
  familyAttendanceView,
  familyDays,
  familyHomeworkView,
  HOMEWORK_DUE_DAYS,
  type AttendanceStatus,
  type FamilyAttendanceView,
  type FamilyHomeworkView,
  type HomeworkStatus,
} from './views/sessions.view';
import { familyMoneyView, type FamilyMoneyView, type MoneyEventRow, type MoneyInvoiceRow, type PayTo } from './views/money.parent';
import { subscriptionOf, type FamilySubscriptionView } from './views/money.student';
import { displayStatus } from '../money/ledger';
import { classPrice } from '../money/pricing';
import { familyStudentView, type FamilyStudentView } from './views/student.view';
import { familyTeacherView, type FamilyTeacherView } from './views/teacher.view';
import { homeDays, type FamilyHomeBase, type FamilyHomeParent, type FamilyHomeStudent } from './views/home.view';
import { FAMILY_EXAMS_SOURCE, type FamilyExamsSource } from './exams.source';

export interface TenantReadContext {
  tz: string;
  graceDays: number;
  /** Where parents transfer the fees. For the parent's money view only. */
  payTo: PayTo | null;
  /** Tenant-local calendar date, YYYY-MM-DD. */
  today: string;
  /** Tenant-local calendar month, YYYY-MM. */
  currentMonth: string;
  now: Date;
}

/** How far ahead the home tells of a cancelled, moved or extra class, and how far back the last class is looked for. */
const CLASS_CHANGE_DAYS = 14;
const LAST_CLASS_DAYS = 60;

/** The groups some days belong to: a student who moved has two in one month. */
const groupsOf = (view: { days: { groupId: string }[] }): string[] => [...new Set(view.days.map((d) => d.groupId))];

@Injectable()
export class FamilyReadService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Inject(CLOCK) private readonly clock: Clock,
    @Inject(FAMILY_EXAMS_SOURCE) private readonly exams: FamilyExamsSource,
    @Inject(ENV) private readonly env: Env,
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
        .map((e) => ({ examId: e.examId, title: e.title, date: e.examDate, percent: e.percent as number }));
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
    return withTenant(this.db, f.tenantId, (trx) => this.loadTeacher(trx, f));
  }

  /** Student summary with group and schedule; same for both scopes. */
  student(f: FamilyContext) {
    return withTenant(this.db, f.tenantId, (trx) => this.loadStudent(trx, f));
  }

  /** Two queries (profile + slug, links). Shared by /family/teacher and the home. */
  async loadTeacher(trx: Transaction<DB>, f: FamilyContext): Promise<FamilyTeacherView> {
    const p = await trx
      .selectFrom('teacher_profiles')
      .selectAll()
      .select((eb) => eb.selectFrom('tenants').select('slug').whereRef('tenants.id', '=', 'teacher_profiles.tenant_id').as('slug'))
      .where('tenant_id', '=', f.tenantId)
      .executeTakeFirst();
    if (!p) throw apiError(401, 'unauthorized', 'Invalid device token');
    const { slug, ...profile } = p;
    const links = await trx
      .selectFrom('teacher_links')
      .select(['platform', 'url'])
      .where('tenant_id', '=', f.tenantId)
      .orderBy('sort_order')
      .orderBy('platform')
      .execute();
    return familyTeacherView(profile, slug ?? null, links, this.env.APP_WEB_URL);
  }

  /** One query (student left join group). Shared by /family/student and the home. */
  async loadStudent(trx: Transaction<DB>, f: FamilyContext): Promise<FamilyStudentView> {
    const r = await trx
      .selectFrom('students as s')
      .leftJoin('groups as g', (j) => j.onRef('g.id', '=', 's.group_id').onRef('g.tenant_id', '=', 's.tenant_id'))
      .select(['s.id', 's.name', 's.status', 's.is_private', 's.private_schedule', sql<string | null>`to_char(s.join_date, 'YYYY-MM-DD')`.as('join_date')])
      .select([
        'g.id as g_id', 'g.name as g_name', 'g.subject as g_subject', 'g.stage as g_stage', 'g.grade_year as g_grade_year',
        'g.is_online as g_is_online', 'g.schedule as g_schedule', 'g.status as g_status',
      ])
      .where('s.tenant_id', '=', f.tenantId)
      .where('s.id', '=', f.studentId)
      .where('s.deleted_at', 'is', null)
      .executeTakeFirst();
    if (!r) throw apiError(401, 'unauthorized', 'Invalid device token');
    const g =
      r.g_id === null
        ? null
        : { id: r.g_id, name: r.g_name!, subject: r.g_subject!, stage: r.g_stage!, grade_year: r.g_grade_year!, is_online: r.g_is_online!, schedule: r.g_schedule, status: r.g_status! };
    return familyStudentView(r, g);
  }

  /** The parent home: money included. One repeatable-read transaction so every piece agrees. */
  homeParent(f: FamilyContext, query: unknown): Promise<FamilyHomeParent> {
    parseBody(z.object({}).strict(), query);
    return withTenant(
      this.db,
      f.tenantId,
      async (trx) => {
        const ctx = await this.tenantContext(trx, f);
        const base = await this.homeBase(trx, f, ctx);
        const money = await this.loadMoney(trx, f, ctx);
        const currentInvoice = money.invoices.find((i) => i.month === ctx.currentMonth && i.status !== 'cancelled') ?? null;
        return {
          ...base,
          scope: 'parent' as const,
          money: {
            currentInvoice,
            outstandingTotal: money.outstandingTotal,
            creditBalance: money.creditBalance,
            classesLeft: money.classesLeft,
            lastPayment: money.payments.find((x) => x.kind === 'payment') ?? null,
          },
        };
      },
      { isolation: 'repeatable read' },
    );
  }

  /** The student home: a subscription state and no money key. Never calls loadMoney (structural, not a filter). */
  homeStudent(f: FamilyContext, query: unknown): Promise<FamilyHomeStudent> {
    parseBody(z.object({}).strict(), query);
    return withTenant(
      this.db,
      f.tenantId,
      async (trx) => {
        const ctx = await this.tenantContext(trx, f);
        const base = await this.homeBase(trx, f, ctx);
        // loadSubscription is scope-safe: it selects month, status and due date only, never an amount.
        return { ...base, scope: 'student' as const, subscription: await this.loadSubscription(trx, f, ctx) };
      },
      { isolation: 'repeatable read' },
    );
  }

  private async homeBase(trx: Transaction<DB>, f: FamilyContext, ctx: TenantReadContext): Promise<Omit<FamilyHomeBase, 'scope'>> {
    const teacher = await this.loadTeacher(trx, f);
    const student = await this.loadStudent(trx, f);
    const att = await this.loadDays<AttendanceStatus>(trx, f, 'attendance', ctx.currentMonth, ctx);
    const hw = await this.loadDays<HomeworkStatus>(trx, f, 'homework', ctx.currentMonth, ctx);
    const latestExam = await this.exams.latest(trx, f);
    // One read for both: the last class with something written, and the changes from today on.
    const classes = student.group ? await classDaysOf(trx, f.tenantId, student.group.id, addDays(ctx.today, -LAST_CLASS_DAYS), addDays(ctx.today, CLASS_CHANGE_DAYS)) : [];
    const last = classes.filter((c) => c.date <= addDays(ctx.today, 1) && (c.topic !== null || c.homework !== null)).at(-1);
    return {
      today: ctx.today,
      month: ctx.currentMonth,
      teacher,
      student,
      attendance: homeDays(att),
      homework: homeDays(hw),
      latestExam,
      classChanges: classes.filter((c) => c.date >= ctx.today || (c.newDate ?? '') >= ctx.today).flatMap(familyClassChange),
      lastClass: last ? { date: last.date, topic: last.topic, homework: last.homework } : null,
    };
  }

  /** A month of the student's group: what was taught, the homework, and the changes. Same for both scopes. */
  classes(f: FamilyContext, query: unknown): Promise<FamilyClassesView> {
    return this.month(f, query, async (trx, month, ctx) => {
      const student = await this.loadStudent(trx, f);
      const rows = student.group ? await classDaysOf(trx, f.tenantId, student.group.id, `${month}-01`, lastDayOfMonth(month)) : [];
      return familyClassesView(rows, month, ctx.today);
    });
  }

  /** A month of attendance, each day with what the class was about. */
  attendance(f: FamilyContext, query: unknown): Promise<FamilyAttendanceView> {
    return this.month(f, query, async (trx, month, ctx) => {
      const view = await this.loadDays<AttendanceStatus>(trx, f, 'attendance', month, ctx);
      return familyAttendanceView(view, await classLogsOf(trx, f.tenantId, groupsOf(view), `${month}-01`, lastDayOfMonth(month)));
    });
  }

  /** A month of homework, each mark with what was asked, and what is asked for the next class. */
  homework(f: FamilyContext, query: unknown): Promise<FamilyHomeworkView> {
    return this.month(f, query, async (trx, month, ctx) => {
      const view = await this.loadDays<HomeworkStatus>(trx, f, 'homework', month, ctx);
      const s = await trx.selectFrom('students').select('group_id').where('tenant_id', '=', f.tenantId).where('id', '=', f.studentId).executeTakeFirst();
      const groupId = s?.group_id ?? null;
      const groups = [...new Set([...groupsOf(view), ...(groupId ? [groupId] : [])])];
      // The first mark of a month is about a homework of the month before.
      const logs = await classLogsOf(trx, f.tenantId, groups, addDays(`${month}-01`, -LAST_CLASS_DAYS), lastDayOfMonth(month));
      return familyHomeworkView(view, logs, { groupId, since: addDays(ctx.today, -HOMEWORK_DUE_DAYS) });
    });
  }

  private month<T>(f: FamilyContext, query: unknown, read: (trx: Transaction<DB>, month: string, ctx: TenantReadContext) => Promise<T>): Promise<T> {
    const q = parseBody(zFamilyMonthQuery, query);
    return withTenant(this.db, f.tenantId, async (trx) => {
      const ctx = await this.tenantContext(trx, f);
      const month = q.month ?? ctx.currentMonth;
      assertFamilyMonth(month, ctx.currentMonth);
      return read(trx, month, ctx);
    });
  }

  private async loadDays<S extends string>(trx: Transaction<DB>, f: FamilyContext, table: 'attendance' | 'homework', month: string, ctx: TenantReadContext) {
    const rows = await trx
      .selectFrom(table)
      .select(['group_id', 'status', 'notes', sql<string>`to_char(date, 'YYYY-MM-DD')`.as('date')])
      .where('tenant_id', '=', f.tenantId)
      .where('student_id', '=', f.studentId)
      .where('date', '>=', `${month}-01`)
      .where('date', '<=', lastDayOfMonth(month))
      .execute();
    return familyDays(rows as { date: string; group_id: string; status: S; notes: string | null }[], f.scope, month, ctx.today);
  }

  /** Parent scope only: invoices, counted payments and credit. Student scope → 403 forbidden_scope. */
  money(f: FamilyContext, query: unknown): Promise<FamilyMoneyView> {
    if (f.scope !== 'parent') throw apiError(403, 'forbidden_scope', 'Not available for this access code');
    parseBody(z.object({}).strict(), query);
    return withTenant(this.db, f.tenantId, async (trx) => this.loadMoney(trx, f, await this.tenantContext(trx, f)), { isolation: 'repeatable read' });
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
        // Only the ones with a title: a plain adjustment's note is the staff's own.
        sql<{ title: string; amount: string }[]>`(
          select coalesce(jsonb_agg(jsonb_build_object('title', a.title, 'amount', a.delta::text) order by a.created_at, a.id), '[]')
          from invoice_adjustments a
          where a.tenant_id = invoices.tenant_id and a.invoice_id = invoices.id and a.title is not null and a.status = 'confirmed')`.as('extras'),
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
    // The credit, and what a class costs him: how many more classes it covers is all the family is told of the price.
    const s = await trx
      .selectFrom('students as s')
      .innerJoin('teacher_profiles as p', 'p.tenant_id', 's.tenant_id')
      .leftJoin('groups as g', (j) => j.onRef('g.id', '=', 's.group_id').onRef('g.tenant_id', '=', 's.tenant_id'))
      .leftJoin('student_credits as c', (j) => j.onRef('c.student_id', '=', 's.id').onRef('c.tenant_id', '=', 's.tenant_id'))
      .select(['c.balance', 's.group_id', 's.is_private', 's.custom_monthly_fee', 's.discount_type', 's.discount_value', 's.discount_is_percent', 'p.sibling_discount_percent'])
      .select(['g.status', 'g.billing_mode', 'g.price_per_month', 'g.price_per_session'])
      .where('s.tenant_id', '=', f.tenantId)
      .where('s.id', '=', f.studentId)
      .executeTakeFirstOrThrow();
    const price = classPrice({
      month: ctx.currentMonth,
      student: {
        joinDate: null,
        groupId: s.group_id,
        isPrivate: s.is_private,
        customMonthlyFee: s.custom_monthly_fee,
        discountType: s.discount_type,
        discountValue: s.discount_value,
        discountIsPercent: s.discount_is_percent,
      },
      group:
        s.group_id && s.status && s.billing_mode && s.price_per_month && s.price_per_session
          ? { id: s.group_id, status: s.status, billingMode: s.billing_mode, pricePerMonth: s.price_per_month, pricePerSession: s.price_per_session }
          : null,
      profile: { halfMonthThreshold: 1, siblingDiscountPercent: s.sibling_discount_percent },
      calendarPercent: 100,
    });
    return familyMoneyView({
      today: ctx.today,
      currentMonth: ctx.currentMonth,
      graceDays: ctx.graceDays,
      payTo: ctx.payTo,
      classPrice: price,
      creditBalance: s.balance,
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
    const r = await sql<{ tz: string; grace: number; wallet: string | null; instapay: string | null; today: string; month: string }>`
      select timezone as tz, grace_days as grace, pay_wallet as wallet, pay_instapay as instapay,
             to_char((${now}::timestamptz at time zone timezone)::date, 'YYYY-MM-DD') as today,
             to_char((${now}::timestamptz at time zone timezone)::date, 'YYYY-MM') as month
      from teacher_profiles where tenant_id = ${f.tenantId}`.execute(trx);
    const p = r.rows[0];
    if (!p) throw apiError(401, 'unauthorized', 'Invalid device token');
    const payTo = p.wallet === null && p.instapay === null ? null : { wallet: p.wallet, instapay: p.instapay };
    return { tz: p.tz, graceDays: p.grace, payTo, today: p.today, currentMonth: p.month, now };
  }
}
