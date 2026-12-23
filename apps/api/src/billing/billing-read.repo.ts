import { Injectable } from '@nestjs/common';
import type { Trx } from './subscription.service';

export const BILLING_READ_REPO = Symbol('BILLING_READ_REPO');

export interface PaymentView {
  id: string;
  kind: 'initial' | 'renewal' | 'upgrade';
  planCode: string;
  planName: string;
  interval: 'month' | 'year';
  amountEgp: string;
  status: 'pending' | 'success' | 'failed' | 'refunded';
  method: string | null;
  createdAt: string;
  paidAt: string | null;
}

/** Read-only projections for the billing endpoints. Explicit column lists: provider_token, fingerprint and raw are never selected. */
export interface BillingReadRepo {
  /** Newest first. */
  payments(trx: Trx, tenantId: string, limit: number): Promise<PaymentView[]>;
  /** Display fields of the active card only. */
  cardDisplay(trx: Trx, tenantId: string): Promise<{ last4: string; brand: string | null } | null>;
}

@Injectable()
export class KyselyBillingReadRepo implements BillingReadRepo {
  async payments(trx: Trx, tenantId: string, limit: number): Promise<PaymentView[]> {
    const rows = await trx
      .selectFrom('billing_payments as p')
      .innerJoin('plans as pl', 'pl.code', 'p.plan_code')
      .select(['p.id', 'p.kind', 'p.plan_code', 'pl.name_ar', 'p.interval', 'p.amount_egp', 'p.status', 'p.method', 'p.created_at', 'p.paid_at'])
      .where('p.tenant_id', '=', tenantId)
      .orderBy('p.created_at', 'desc')
      .orderBy('p.id', 'desc')
      .limit(limit)
      .execute();
    return rows.map((r) => ({
      id: r.id, kind: r.kind, planCode: r.plan_code, planName: r.name_ar, interval: r.interval, amountEgp: r.amount_egp, status: r.status,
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
