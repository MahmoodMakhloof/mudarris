import { Injectable, OnModuleInit } from '@nestjs/common';
import type { Transaction } from 'kysely';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { FeedRegistry } from '../sync/feed.registry';
import {
  loadCalendarViews,
  loadInvoiceAdjustmentViews,
  loadInvoiceViews,
  loadMoneyConflictViews,
  loadPaymentEventViews,
  loadStudentCreditViews,
} from './money.views';

const byKey = <V>(views: V[], key: (v: V) => string): Map<string, object> => new Map(views.map((v) => [key(v), v as object]));

/** Registers the money entities in the change feed (permissions per Global Constraints). */
@Injectable()
export class MoneyFeed implements OnModuleInit {
  constructor(private readonly registry: FeedRegistry) {}

  onModuleInit(): void {
    this.registry.register({
      entity: 'invoices',
      permission: Permission.ViewInvoices,
      load: async (trx: Transaction<DB>, ids) => byKey(await loadInvoiceViews(trx, ids), (v) => v.id),
    });
    this.registry.register({
      entity: 'invoice_adjustments',
      permission: Permission.ViewInvoices,
      load: async (trx: Transaction<DB>, ids) => byKey(await loadInvoiceAdjustmentViews(trx, ids), (v) => v.id),
    });
    this.registry.register({
      entity: 'billing_calendar',
      permission: Permission.ViewInvoices,
      load: async (trx: Transaction<DB>, ids) => byKey(await loadCalendarViews(trx, ids), (v) => v.id),
    });
    this.registry.register({
      entity: 'payment_events',
      permission: Permission.ViewPayments,
      load: async (trx: Transaction<DB>, ids) => byKey(await loadPaymentEventViews(trx, ids), (v) => v.id),
    });
    this.registry.register({
      entity: 'student_credits',
      permission: Permission.ViewPayments,
      load: async (trx: Transaction<DB>, ids) => byKey(await loadStudentCreditViews(trx, ids), (v) => v.studentId),
    });
    this.registry.register({
      entity: 'money_conflicts',
      permission: Permission.ViewPayments,
      load: async (trx: Transaction<DB>, ids) => byKey(await loadMoneyConflictViews(trx, ids), (v) => v.id),
    });
  }
}
