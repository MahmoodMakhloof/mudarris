import { Inject, Injectable } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { AuditService } from '../audit/audit.service';
import { BILLING_STORE, type BillingStore } from '../billing/billing.store';
import { PLAN_CATALOG, toPlan, type PlanCatalog } from '../billing/plan-catalog';
import { newPlanCode, type BillingSettings, type Plan, type PlanCode } from '../billing/plans';
import { toPiasters } from '../billing/piasters';
import { apiError } from '../common/api-error';
import type { DB } from '../db/schema';
import { mustHaveReason } from './admin.service';

/** Everything about a plan an admin decides (its code is ours and never changes). */
export type PlanInput = Omit<Plan, 'code'>;

/** How many teachers are on a plan (cancelled subscriptions are nobody's plan any more). */
export interface PlanTeachers { paying: number; trial: number; suspended: number }

/** One line of «آخر التغييرات»: [before, after] per changed field; a new plan has no before. */
export interface PlanChange {
  at: string;
  action: string;
  /** The admin's e-mail; null for the shared API token, which names nobody. */
  by: string | null;
  reason: string;
  planName: string | null;
  changes: Record<string, [unknown, unknown]>;
}

const HISTORY = 20;
const PLAN_FIELDS = ['nameAr', 'tagline', 'priceMonthEgp', 'priceYearEgp', 'maxStudents', 'maxAssistants', 'recommended', 'visible'] as const;
const SETTINGS_FIELDS = ['trialDays', 'trialPlanCode', 'pricesPublic'] as const;

function diff<T extends object>(fields: readonly (keyof T & string)[], before: T, after: T): Record<string, [unknown, unknown]> {
  return Object.fromEntries(fields.filter((f) => before[f] !== after[f]).map((f) => [f, [before[f], after[f]]]));
}

/** A slipped digit is the usual mistake here, and it would reach every teacher: the year costs from one to twelve months. */
function assertPrices(p: PlanInput): void {
  const [month, year] = [toPiasters(p.priceMonthEgp), toPiasters(p.priceYearEgp)];
  if (month <= 0n) throw apiError(400, 'validation_failed', 'priceMonthEgp: must be more than zero');
  if (year < month || year > month * 12n) throw apiError(400, 'validation_failed', 'priceYearEgp: must be between one and twelve monthly prices');
}

const toRow = (p: PlanInput) => ({
  name_ar: p.nameAr,
  tagline: p.tagline,
  is_recommended: p.recommended,
  is_active: p.visible,
  price_month_egp: p.priceMonthEgp,
  price_year_egp: p.priceYearEgp,
  max_students: p.maxStudents,
  max_assistants: p.maxAssistants,
});

/**
 * The plans page (/admin/plans): the only writer of `plans` and `billing_settings`. What a change does:
 * - a price: new subscriptions at once; teachers already paying from their next renewal (BillingJob keeps an amount it
 *   has already written to somebody). Money already taken and links already open are never touched.
 * - limits and the name: everyone on the plan at once, their devices included. Nobody loses a student: a teacher above a
 *   lowered limit just cannot add more, so lowering one below somebody's usage asks for a second yes.
 * - hiding: nobody new can choose the plan; whoever is on it keeps it and keeps renewing it. That is also the way to
 *   raise a price for new teachers only: hide the plan and add another.
 * Every change is one transaction with its `admin.*` audit row (tenant null).
 */
@Injectable()
export class AdminPlansService {
  constructor(
    @Inject(BILLING_STORE) private readonly store: BillingStore,
    @Inject(PLAN_CATALOG) private readonly catalog: PlanCatalog,
    private readonly audit: AuditService,
  ) {}

  /** Every plan, cheapest first, with the teachers on it, and the latest changes. */
  list(): Promise<{ plans: (Plan & { teachers: PlanTeachers })[]; history: PlanChange[] }> {
    return this.store.platform(async (trx) => {
      const plans = await this.catalog.all(trx);
      const counts = await trx
        .selectFrom('subscriptions')
        .select(['plan_code', 'status', sql<number>`count(*)::int`.as('n')])
        .where('status', '<>', 'cancelled')
        .groupBy(['plan_code', 'status'])
        .execute();
      const n = (code: PlanCode, ...status: string[]) => counts.filter((c) => c.plan_code === code && status.includes(c.status)).reduce((a, c) => a + c.n, 0);
      return {
        plans: plans.map((p) => ({ ...p, teachers: { paying: n(p.code, 'active', 'past_due'), trial: n(p.code, 'trial'), suspended: n(p.code, 'suspended') } })),
        history: await this.history(trx),
      };
    });
  }

  settings(): Promise<BillingSettings> {
    return this.store.platform((trx) => this.catalog.settings(trx));
  }

  create(input: PlanInput, reason: string, actorId: string | null = null): Promise<Plan> {
    reason = mustHaveReason(reason);
    assertPrices(input);
    return this.store.platform(async (trx) => {
      await this.lock(trx);
      await this.assertNameFree(trx, input);
      if (input.recommended) await this.clearRecommended(trx);
      const r = await trx
        .insertInto('plans')
        .values({ code: newPlanCode(), ...toRow(input), features: '{}', sort: sql<number>`(select coalesce(max(sort), 0) + 1 from plans)` })
        .returningAll()
        .executeTakeFirstOrThrow();
      const plan = toPlan(r);
      const changes = Object.fromEntries(PLAN_FIELDS.map((f) => [f, [null, plan[f]]]));
      await this.audit.record(trx, { tenantId: null, actorType: 'admin', actorId, action: 'admin.plan_created', entity: 'plan', data: { reason, code: plan.code, name: plan.nameAr, changes } });
      return plan;
    });
  }

  /**
   * Replaces everything about a plan. Lowering a limit below what some teachers already use answers 409
   * `plan_limits_in_use` with how many (`details.teachers`); the same request with `confirm` goes through.
   */
  update(code: PlanCode, input: PlanInput, opts: { reason: string; confirm?: boolean }, actorId: string | null = null): Promise<Plan> {
    const reason = mustHaveReason(opts.reason);
    assertPrices(input);
    return this.store.platform(async (trx) => {
      await this.lock(trx);
      const before = await this.catalog.get(trx, code);
      const after: Plan = { ...input, code };
      const changes = diff<Plan>(PLAN_FIELDS, before, after);
      if (Object.keys(changes).length === 0) return before;

      if (before.visible && !after.visible && !(await this.catalog.all(trx)).some((p) => p.visible && p.code !== code)) throw apiError(409, 'last_visible_plan');
      await this.assertNameFree(trx, input, code);
      if (!opts.confirm) {
        const teachers = await this.teachersAbove(trx, before, after);
        if (teachers > 0) throw apiError(409, 'plan_limits_in_use', `${teachers} teachers use more than the new limits`, { teachers });
      }
      if (after.recommended && !before.recommended) await this.clearRecommended(trx);
      await trx.updateTable('plans').set(toRow(input)).where('code', '=', code).execute();
      // The name and the limits are mirrored to every teacher's devices (0041).
      if ('nameAr' in changes || 'maxStudents' in changes || 'maxAssistants' in changes) await sql`select refresh_plan_summaries(${code})`.execute(trx);
      await this.audit.record(trx, { tenantId: null, actorType: 'admin', actorId, action: 'admin.plan_updated', entity: 'plan', data: { reason, code, name: after.nameAr, changes } });
      return after;
    });
  }

  /** The free trial (for teachers who sign up from now on) and whether the website shows prices. */
  updateSettings(input: BillingSettings, reason: string, actorId: string | null = null): Promise<BillingSettings> {
    reason = mustHaveReason(reason);
    return this.store.platform(async (trx) => {
      await this.lock(trx);
      const before = await this.catalog.settings(trx);
      const changes = diff<BillingSettings>(SETTINGS_FIELDS, before, input);
      if (Object.keys(changes).length === 0) return before;
      const names = new Map((await this.catalog.all(trx)).map((p) => [p.code, p.nameAr]));
      if (!names.has(input.trialPlanCode)) throw apiError(404, 'plan_not_found');
      await trx
        .updateTable('billing_settings')
        .set({ trial_days: input.trialDays, trial_plan_code: input.trialPlanCode, prices_public: input.pricesPublic, updated_at: sql<Date>`now()` })
        .execute();
      // The history reads by itself: names, not codes.
      if (changes.trialPlanCode) changes.trialPlanCode = [names.get(before.trialPlanCode), names.get(input.trialPlanCode)];
      await this.audit.record(trx, { tenantId: null, actorType: 'admin', actorId, action: 'admin.billing_settings_changed', entity: 'billing_settings', data: { reason, changes } });
      return input;
    });
  }

  /** One change at a time: every rule here looks at more than one row (names, recommended, the last visible plan). */
  private async lock(trx: Transaction<DB>): Promise<void> {
    await trx.selectFrom('billing_settings').select('id').forUpdate().execute();
  }

  private async assertNameFree(trx: Transaction<DB>, p: PlanInput, code?: PlanCode): Promise<void> {
    if (!p.visible) return;
    if ((await this.catalog.all(trx)).some((x) => x.visible && x.code !== code && x.nameAr === p.nameAr)) throw apiError(409, 'plan_name_taken');
  }

  private async clearRecommended(trx: Transaction<DB>): Promise<void> {
    await trx.updateTable('plans').set({ is_recommended: false }).where('is_recommended', '=', true).execute();
  }

  /** Teachers on the plan who already use more than a limit this change lowers. */
  private async teachersAbove(trx: Transaction<DB>, before: Plan, after: Plan): Promise<number> {
    const students = after.maxStudents !== null && (before.maxStudents === null || after.maxStudents < before.maxStudents) ? after.maxStudents : null;
    const assistants = after.maxAssistants < before.maxAssistants ? after.maxAssistants : null;
    if (students === null && assistants === null) return 0;
    const { rows } = await sql<{ n: number }>`
      select count(*)::int as n from subscriptions s
      where s.plan_code = ${after.code} and s.status <> 'cancelled' and (
        (${students}::int is not null and (select count(*) from students st where st.tenant_id = s.tenant_id and st.status = 'active' and st.deleted_at is null) > ${students}::int)
        or (${assistants}::int is not null and (select count(*) from memberships m where m.tenant_id = s.tenant_id and m.status = 'active' and m.role in ('assistant', 'supervisor', 'cashier')) > ${assistants}::int))`.execute(trx);
    return rows[0].n;
  }

  private async history(trx: Transaction<DB>): Promise<PlanChange[]> {
    const rows = await trx
      .selectFrom('audit_log as a')
      .leftJoin('platform_admins as u', 'u.id', 'a.actor_id')
      .select(['a.at', 'a.action', 'a.data', 'u.email'])
      .where('a.tenant_id', 'is', null)
      .where('a.entity', 'in', ['plan', 'billing_settings'])
      .orderBy('a.at', 'desc')
      .orderBy('a.id', 'desc')
      .limit(HISTORY)
      .execute();
    return rows.map((r) => {
      const d = r.data as { reason: string; name?: string; changes: PlanChange['changes'] };
      return { at: r.at.toISOString(), action: r.action, by: r.email, reason: d.reason, planName: d.name ?? null, changes: d.changes };
    });
  }
}
