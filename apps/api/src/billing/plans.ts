/**
 * Plan catalogue. Pinned against the migration 0031 seed by plans.spec.ts and
 * test/billing/migration-0031.e2e-spec.ts: change all three together.
 * Prices are decimal strings (EGP); annual = 10 x monthly, charged once upfront.
 */
export type PlanCode = 'basic' | 'pro' | 'center';
export type BillingInterval = 'month' | 'year';

export interface PlanDef {
  nameAr: string;
  priceMonthEgp: string;
  priceYearEgp: string;
  /** null = unlimited. */
  maxStudents: number | null;
  maxAssistants: number;
}

export const PLANS: Record<PlanCode, PlanDef> = {
  basic: { nameAr: 'أساسي', priceMonthEgp: '199.00', priceYearEgp: '1990.00', maxStudents: 120, maxAssistants: 1 },
  pro: { nameAr: 'محترف', priceMonthEgp: '399.00', priceYearEgp: '3990.00', maxStudents: 400, maxAssistants: 5 },
  center: { nameAr: 'سنتر', priceMonthEgp: '699.00', priceYearEgp: '6990.00', maxStudents: null, maxAssistants: 15 },
};

export const PLAN_CODES = Object.keys(PLANS) as PlanCode[];
/** Free trial length; the trial has Pro limits and needs no card. */
export const TRIAL_DAYS = 30;

export const planPrice = (code: PlanCode, interval: BillingInterval): string =>
  interval === 'year' ? PLANS[code].priceYearEgp : PLANS[code].priceMonthEgp;
