import { randomInt } from 'node:crypto';
import { toPiasters } from './piasters';

/**
 * Plans live in the `plans` table and are managed from the admin panel (/admin/plans): names, prices, limits, which ones
 * teachers can choose. Nothing here or anywhere else in code says what a plan costs or allows; read them through
 * PlanCatalog, in the caller's transaction, so every price and limit in one decision comes from one snapshot.
 */
export type BillingInterval = 'month' | 'year';
/** A plan's permanent id (`pro`, `p_7k2m9x`). Teachers never see it: they see the name, which an admin can change. */
export type PlanCode = string;
export const PLAN_CODE_RE = /^[a-z][a-z0-9_]{1,31}$/;

export interface PlanLimits {
  /** null = unlimited. */
  maxStudents: number | null;
  maxAssistants: number;
}

export interface Plan extends PlanLimits {
  code: PlanCode;
  nameAr: string;
  /** One line on who the plan is for (pricing page); may be empty. */
  tagline: string;
  /** At most one plan: the one the pricing page points most teachers at. */
  recommended: boolean;
  /** False = hidden: nobody new can choose it, whoever is on it keeps renewing it. */
  visible: boolean;
  priceMonthEgp: string;
  priceYearEgp: string;
}

export interface BillingSettings {
  /** Length of a new teacher's free trial. A running trial keeps the end it was given. */
  trialDays: number;
  /** The plan whose limits a new trial has. */
  trialPlanCode: PlanCode;
  /** Whether the website shows plans and prices. The app always does: a signed-in owner has to be able to subscribe. */
  pricesPublic: boolean;
}

export const priceOf = (p: Plan, interval: BillingInterval): string => (interval === 'year' ? p.priceYearEgp : p.priceMonthEgp);

/** "Lower" and "higher" plan mean the monthly price, so an admin never has to keep a ranking by hand. */
export const comparePlans = (a: Plan, b: Plan): number => {
  const d = toPiasters(a.priceMonthEgp) - toPiasters(b.priceMonthEgp);
  return d === 0n ? 0 : d < 0n ? -1 : 1;
};

export const exceedsLimits = (limits: PlanLimits, usage: { students: number; assistants: number }): boolean =>
  (limits.maxStudents !== null && usage.students > limits.maxStudents) || usage.assistants > limits.maxAssistants;

/** The id of a new plan: random, because a name can change and two plans may have had the same one. */
export function newPlanCode(): PlanCode {
  const abc = 'abcdefghijkmnpqrstuvwxyz23456789';
  return `p_${Array.from({ length: 8 }, () => abc[randomInt(abc.length)]).join('')}`;
}
