import { Injectable } from '@nestjs/common';
import type { Trx } from './subscription.service';

export const BILLING_READ_REPO = Symbol('BILLING_READ_REPO');

export interface PlanView {
  code: 'basic' | 'pro' | 'center';
  nameAr: string;
  priceMonthEgp: string;
  priceYearEgp: string;
  maxStudents: number | null;
  maxAssistants: number;
}

export interface PaymentView {
  id: string;
  kind: 'initial' | 'renewal' | 'upgrade';
  planCode: string;
  interval: 'month' | 'year';
  amountEgp: string;
  status: 'pending' | 'success' | 'failed' | 'refunded';
  method: string | null;
  createdAt: string;
  paidAt: string | null;
}

/** Read-only projections for the billing endpoints. Explicit column lists: provider_token, fingerprint and raw are never selected. */
export interface BillingReadRepo {
  activePlans(trx: Trx): Promise<PlanView[]>;
  /** Newest first. */
  payments(trx: Trx, tenantId: string, limit: number): Promise<PaymentView[]>;
  /** Display fields of the active card only. */
  cardDisplay(trx: Trx, tenantId: string): Promise<{ last4: string; brand: string | null } | null>;
}

@Injectable()
export class KyselyBillingReadRepo implements BillingReadRepo {
  async activePlans(trx: Trx): Promise<PlanView[]> {
    const rows = await trx
      .selectFrom('plans')
      .select(['code', 'name_ar', 'price_month_egp', 'price_year_egp', 'max_students', 'max_assistants'])
      .where('is_active', '=', true)
      .orderBy('sort')
      .execute();
    return rows.map((r) => ({
      code: r.code, nameAr: r.name_ar, priceMonthEgp: r.price_month_egp, priceYearEgp: r.price_year_egp,
      maxStudents: r.max_students, maxAssistants: r.max_assistants,
    }));
  }

  async payments(trx: Trx, tenantId: string, limit: number): Promise<PaymentView[]> {
    const rows = await trx
      .selectFrom('billing_payments')
      .select(['id', 'kind', 'plan_code', 'interval', 'amount_egp', 'status', 'method', 'created_at', 'paid_at'])
      .where('tenant_id', '=', tenantId)
      .orderBy('created_at', 'desc')
      .orderBy('id', 'desc')
      .limit(limit)
      .execute();
    return rows.map((r) => ({
      id: r.id, kind: r.kind, planCode: r.plan_code, interval: r.interval, amountEgp: r.amount_egp, status: r.status,
      method: r.method, createdAt: r.created_at.toISOString(), paidAt: r.paid_at ? r.paid_at.toISOString() : null,
    }));
  }

  async cardDisplay(trx: Trx, tenantId: string): Promise<{ last4: string; brand: string | null } | null> {
    const r = await trx
      .selectFrom('billing_cards')
      .select(['last4', 'brand'])
      .where('tenant_id', '=', tenantId)
      .where('is_active', '=', true)
      .orderBy('created_at', 'desc')
      .limit(1)
      .executeTakeFirst();
    return r ? { last4: r.last4, brand: r.brand } : null;
  }
}
