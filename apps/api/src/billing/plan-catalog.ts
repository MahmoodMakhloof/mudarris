import { Injectable, Module } from '@nestjs/common';
import type { Selectable, Transaction } from 'kysely';
import { apiError } from '../common/api-error';
import type { DB, PlansTable } from '../db/schema';
import type { BillingSettings, Plan, PlanCode } from './plans';

export const PLAN_CATALOG = Symbol('PLAN_CATALOG');

/** Reads the plans and the trial settings in the caller's transaction (any context: everyone may read them). */
export interface PlanCatalog {
  /** Cheapest first, hidden ones included. */
  all(trx: Transaction<DB>): Promise<Plan[]>;
  /** One plan, hidden or not: whoever is on a hidden plan still renews it. Unknown code: 404 `plan_not_found`. */
  get(trx: Transaction<DB>, code: PlanCode): Promise<Plan>;
  settings(trx: Transaction<DB>): Promise<BillingSettings>;
}

export const toPlan = (r: Selectable<PlansTable>): Plan => ({
  code: r.code,
  nameAr: r.name_ar,
  tagline: r.tagline,
  recommended: r.is_recommended,
  visible: r.is_active,
  priceMonthEgp: r.price_month_egp,
  priceYearEgp: r.price_year_egp,
  maxStudents: r.max_students,
  maxAssistants: r.max_assistants,
});

@Injectable()
export class KyselyPlanCatalog implements PlanCatalog {
  async all(trx: Transaction<DB>): Promise<Plan[]> {
    const rows = await trx.selectFrom('plans').selectAll().orderBy('price_month_egp').orderBy('sort').orderBy('code').execute();
    return rows.map(toPlan);
  }

  async get(trx: Transaction<DB>, code: PlanCode): Promise<Plan> {
    const r = await trx.selectFrom('plans').selectAll().where('code', '=', code).executeTakeFirst();
    if (!r) throw apiError(404, 'plan_not_found');
    return toPlan(r);
  }

  async settings(trx: Transaction<DB>): Promise<BillingSettings> {
    const r = await trx.selectFrom('billing_settings').selectAll().executeTakeFirstOrThrow();
    return { trialDays: r.trial_days, trialPlanCode: r.trial_plan_code, pricesPublic: r.prices_public };
  }
}

/** On its own because sign-up (AuthModule) needs it too, and BillingModule already depends on AuthModule. */
@Module({ providers: [{ provide: PLAN_CATALOG, useClass: KyselyPlanCatalog }], exports: [PLAN_CATALOG] })
export class PlanCatalogModule {}
