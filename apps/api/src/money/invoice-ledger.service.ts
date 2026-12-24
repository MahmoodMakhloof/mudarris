import { Injectable } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { OnboardingService } from '../billing/onboarding.service';
import { AuditService, type AuditAction } from '../audit/audit.service';
import { addMonths } from '../common/dates';
import { newId } from '../common/ids';
import { formatMoney, parseMoney, sumMoney } from '../common/money';
import type { DB, InvoicesTable } from '../db/schema';
import { CommandRejection } from '../sync/commands/command.types';
import { deriveInvoiceState, type InvoiceStatus, type LedgerEvent, voidedPaymentConflict } from './ledger';
import { invoiceId } from './money-ids';
import { computeInvoiceAmount, dueDay, type PricingInputs, type PricingSource, pricingInputsFor, unbillablePricing } from './pricing';

export type AuditActor = { type: 'staff'; id: string } | { type: 'system' };

/** What money audit entries carry as `before`/`after`. */
export interface InvoiceMoney {
  gross: string;
  discount: string;
  net: string;
  collected: string;
  status: InvoiceStatus;
}

export type InvoiceOrigin = InvoicesTable['origin'];

export interface EnsureInvoiceOptions {
  /** Insert a zero-amount monthly invoice when the student-month is not billable (e.g. a payment must land somewhere). */
  allowUnbillable?: boolean;
  /** Return null instead of creating a per-session invoice with 0 sessions. */
  skipEmptySessions?: boolean;
  /** Who the audit entry names; default system. */
  actor?: AuditActor;
}

export const auditActor = (a: AuditActor) => (a.type === 'staff' ? { actorType: 'staff' as const, actorId: a.id } : { actorType: 'system' as const, actorId: null });

export const moneyOf = (r: { gross: string; discount: string; net: string; collected: string; status: InvoiceStatus }): InvoiceMoney => ({
  gross: r.gross,
  discount: r.discount,
  net: r.net,
  collected: r.collected,
  status: r.status,
});

/**
 * Invoice rows and their derived cache. Every method runs inside the caller's tenant
 * transaction, which must come from SyncWriter.run (R6): the tenant seq lock taken there
 * also serialises concurrent recomputes of the same invoice/student.
 */
@Injectable()
export class InvoiceLedger {
  constructor(
    private readonly audit: AuditService,
    private readonly onboarding: OnboardingService,
  ) {}

  /** Creates the (student, month) invoice from the current billing rules if it does not exist yet. */
  async ensureInvoice(
    trx: Transaction<DB>,
    tenantId: string,
    studentId: string,
    month: string,
    origin: InvoiceOrigin,
    opts: EnsureInvoiceOptions = {},
  ): Promise<{ id: string; created: boolean } | null> {
    const id = invoiceId(studentId, month);
    const existing = await trx.selectFrom('invoices').select('id').where('id', '=', id).executeTakeFirst();
    if (existing) return { id, created: false };

    const { src, billDay } = await this.loadPricingSource(trx, tenantId, studentId, month);
    let pricing = pricingInputsFor(src);
    let sessionCount: number | null = null;
    if (!pricing) {
      if (!opts.allowUnbillable) return null;
      pricing = unbillablePricing(src);
    } else if (pricing.mode === 'per_session') {
      sessionCount = await this.sessionCount(trx, studentId, month);
      if (sessionCount === 0 && opts.skipEmptySessions) return null;
    }
    const amount = computeInvoiceAmount(pricing, sessionCount ?? 0);
    // I1: the stored status is derived like any recompute (no events yet): net 0 → paid, else pending.
    const status = deriveInvoiceState(parseMoney(amount.net), false, []).status;

    const inserted = await trx
      .insertInto('invoices')
      .values({
        id,
        tenant_id: tenantId,
        student_id: studentId,
        month,
        group_id: pricing.groupId,
        mode: pricing.mode,
        session_count: sessionCount,
        pricing: JSON.stringify(pricing),
        gross: amount.gross,
        discount: amount.discount,
        issued_on: `${month}-${String(billDay).padStart(2, '0')}`,
        due_on: dueDay(month, billDay, pricing.mode, src.student.joinDate),
        origin,
        status,
      })
      .onConflict((oc) => oc.columns(['tenant_id', 'student_id', 'month']).doNothing())
      .returning(['id'])
      .executeTakeFirst();
    if (!inserted) return { id, created: false };

    const action: AuditAction = origin === 'job' ? 'invoice.generated' : 'invoice.created';
    await this.audit.record(trx, {
      tenantId,
      ...auditActor(opts.actor ?? { type: 'system' }),
      action,
      entity: 'invoice',
      entityId: id,
      data: {
        studentId,
        month,
        origin,
        before: null,
        after: { gross: amount.gross, discount: amount.discount, net: amount.net, collected: '0.00', status } satisfies InvoiceMoney,
      },
    });
    await this.onboarding.reachSafe(trx, tenantId, 'invoices_issued');
    return { id, created: true };
  }

  /**
   * Brings back an invoice the server cancelled by itself (a holiday month, a month without classes) with nothing of the month's own on
   * it: an extra is about to be. A holiday that is billed again, or a class, prices it like any unpaid invoice. The caller recomputes.
   */
  async reviveEmpty(trx: Transaction<DB>, tenantId: string, id: string): Promise<void> {
    const inv = await trx.selectFrom('invoices').select(['student_id', 'month', 'pricing', 'cancel_reason']).where('id', '=', id).executeTakeFirstOrThrow();
    const pricing =
      inv.cancel_reason === 'no_sessions' ? (inv.pricing as PricingInputs) : unbillablePricing((await this.loadPricingSource(trx, tenantId, inv.student_id, inv.month)).src);
    await trx
      .updateTable('invoices')
      .set({
        cancelled_at: null,
        cancel_reason: null,
        status: 'pending',
        pricing: JSON.stringify(pricing),
        mode: pricing.mode,
        group_id: pricing.groupId,
        session_count: pricing.mode === 'per_session' ? 0 : null,
        gross: '0.00',
        discount: '0.00',
      })
      .where('id', '=', id)
      .execute();
  }

  /**
   * Re-derives the invoice cache (collected, overpaid, last_reopen_ts, status) from its full
   * event ledger, maintains the overpayment conflict and recomputes the student's credit.
   * Idempotent: an unchanged state rewrites identical values (no feed seq, no audit).
   */
  async recompute(trx: Transaction<DB>, tenantId: string, id: string, actor: AuditActor): Promise<{ before: InvoiceMoney; after: InvoiceMoney }> {
    const inv = await trx
      .selectFrom('invoices')
      .select(['id', 'student_id', 'gross', 'discount', 'net', 'collected', 'overpaid', 'status', 'last_reopen_ts', 'cancelled_at'])
      .where('id', '=', id)
      .forUpdate()
      .executeTakeFirst();
    if (!inv) throw new CommandRejection('not_found', 'Invoice not found');

    const events = await this.ledgerEvents(trx, id);
    const state = deriveInvoiceState(parseMoney(inv.net), inv.cancelled_at != null, events);
    const collected = formatMoney(state.collected);
    const overpaid = formatMoney(state.overpaid);

    // Skip a no-op write: the generated `net` column is NULL in NEW inside BEFORE UPDATE
    // triggers, so touch_updated_at would see any UPDATE as a change and bump the seq.
    const unchanged =
      inv.collected === collected &&
      inv.overpaid === overpaid &&
      inv.status === state.status &&
      (inv.last_reopen_ts?.getTime() ?? null) === (state.lastReopenTs?.getTime() ?? null);
    if (!unchanged) {
      await trx
        .updateTable('invoices')
        .set({ collected, overpaid, last_reopen_ts: state.lastReopenTs, status: state.status })
        .where('id', '=', id)
        .execute();
    }

    await this.syncConflict(trx, tenantId, actor, {
      kind: 'overpayment',
      studentId: inv.student_id,
      invoiceId: id,
      amount: state.overpaid,
    });
    // R13: derived per event from the event set (never raised at arrival time), so arrival order cannot change it.
    await this.syncVoidedConflict(trx, tenantId, actor, inv.student_id, id, events);
    await this.recomputeCredit(trx, tenantId, inv.student_id, actor);

    return { before: moneyOf(inv), after: moneyOf({ ...inv, collected, status: state.status }) };
  }

  /** Every payment/credit/reopen event of the invoice as ledger input (with seen ids and restore pointers). */
  async ledgerEvents(trx: Transaction<DB>, id: string): Promise<LedgerEvent[]> {
    const rows = await trx
      .selectFrom('payment_events')
      .select(['id', 'kind', 'amount', 'effective_ts', 'seen_event_ids', 'restores_event_id'])
      .where('invoice_id', '=', id)
      .where('kind', 'in', ['payment', 'credit', 'reopen'])
      .execute();
    return rows.map((e) => ({
      id: e.id,
      kind: e.kind as LedgerEvent['kind'],
      amount: e.amount == null ? null : parseMoney(e.amount),
      effectiveTs: e.effective_ts,
      seenEventIds: e.seen_event_ids,
      restoresEventId: e.restores_event_id,
    }));
  }

  /** Event ids staff acknowledged on the invoice's resolved voided_payment conflicts (R13). */
  async acknowledgedVoidedEventIds(trx: Transaction<DB>, invoiceId: string): Promise<Set<string>> {
    const rows = await trx
      .selectFrom('money_conflicts')
      .select('acknowledged_event_ids')
      .where('invoice_id', '=', invoiceId)
      .where('kind', '=', 'voided_payment')
      .where('acknowledged_event_ids', 'is not', null)
      .execute();
    return new Set(rows.flatMap((r) => r.acknowledged_event_ids ?? []));
  }

  /**
   * R13: keeps at most one open voided_payment conflict per invoice covering exactly the unseen,
   * unrestored, unacknowledged voided payment events (ledger.voidedPaymentConflict): opens it,
   * follows its event set while open, resolves it `cleared` when the set becomes empty. A newly
   * voided event after an acknowledgement opens a conflict holding only the new event.
   */
  private async syncVoidedConflict(
    trx: Transaction<DB>,
    tenantId: string,
    actor: AuditActor,
    studentId: string,
    invoiceId: string,
    events: LedgerEvent[],
  ): Promise<void> {
    const derived = voidedPaymentConflict(events, await this.acknowledgedVoidedEventIds(trx, invoiceId));
    const open = await trx
      .selectFrom('money_conflicts')
      .select(['id', 'amount', 'event_ids'])
      .where('status', '=', 'open')
      .where('kind', '=', 'voided_payment')
      .where('invoice_id', '=', invoiceId)
      .executeTakeFirst();
    const amount = formatMoney(derived.amount);
    const eventIds = JSON.stringify(derived.eventIds);

    if (derived.eventIds.length > 0) {
      if (!open) {
        const id = newId();
        await trx
          .insertInto('money_conflicts')
          .values({ id, tenant_id: tenantId, student_id: studentId, invoice_id: invoiceId, kind: 'voided_payment', amount, event_ids: eventIds })
          .execute();
        await this.audit.record(trx, {
          tenantId,
          ...auditActor(actor),
          action: 'money_conflict.raised',
          entity: 'money_conflict',
          entityId: id,
          data: { kind: 'voided_payment', studentId, invoiceId, amount, eventIds: derived.eventIds },
        });
      } else if (open.amount !== amount || JSON.stringify(open.event_ids ?? []) !== eventIds) {
        await trx.updateTable('money_conflicts').set({ amount, event_ids: eventIds }).where('id', '=', open.id).where('status', '=', 'open').execute();
      }
    } else if (open) {
      await trx
        .updateTable('money_conflicts')
        .set({ status: 'resolved', resolution: 'cleared', resolved_by: actor.type === 'staff' ? actor.id : null, resolved_at: sql<Date>`now()` })
        .where('id', '=', open.id)
        .where('status', '=', 'open')
        .execute();
      await this.audit.record(trx, {
        tenantId,
        ...auditActor(actor),
        action: 'money_conflict.resolved',
        entity: 'money_conflict',
        entityId: open.id,
        data: { kind: 'voided_payment', studentId, invoiceId, resolution: 'cleared' },
      });
    }
  }

  /**
   * balance = Σ invoices.overpaid − Σ counted credit events − Σ refunds (signed). A negative
   * balance opens/updates the student's credit_overdrawn conflict; otherwise it is cleared.
   */
  async recomputeCredit(trx: Transaction<DB>, tenantId: string, studentId: string, actor: AuditActor): Promise<string> {
    const { rows } = await sql<{ overpaid: string; credits: string; refunds: string }>`
      select
        (select coalesce(sum(overpaid), 0)::text from invoices where student_id = ${studentId}) as overpaid,
        (select coalesce(sum(e.amount), 0)::text
           from payment_events e join invoices i on i.id = e.invoice_id
          where e.student_id = ${studentId} and e.kind = 'credit'
            and (i.last_reopen_ts is null or e.effective_ts >= i.last_reopen_ts)) as credits,
        (select coalesce(sum(amount), 0)::text from payment_events where student_id = ${studentId} and kind = 'refund') as refunds`.execute(trx);
    const r = rows[0];
    const balance = parseMoney(r.overpaid) - sumMoney([parseMoney(r.credits), parseMoney(r.refunds)]);
    const formatted = formatMoney(balance);

    const current = await trx.selectFrom('student_credits').select('balance').where('student_id', '=', studentId).executeTakeFirst();
    if (current) {
      if (current.balance !== formatted) {
        await trx.updateTable('student_credits').set({ balance: formatted }).where('student_id', '=', studentId).execute();
      }
    } else if (balance !== 0n) {
      await trx.insertInto('student_credits').values({ student_id: studentId, tenant_id: tenantId, balance: formatted }).execute();
    }

    await this.syncConflict(trx, tenantId, actor, {
      kind: 'credit_overdrawn',
      studentId,
      invoiceId: null,
      amount: balance < 0n ? -balance : 0n,
    });
    return formatted;
  }

  /**
   * Keeps at most one open conflict of `kind` per invoice (overpayment) or
   * per student (credit_overdrawn): opens it when amount > 0, follows the amount while open, and
   * resolves it as `cleared` when the amount returns to 0.
   *
   * R9: a conflict a staff member resolved (money_conflict.resolve) carries the amount they
   * acknowledged (`acknowledged_amount`, at most one live (> 0) watermark per key). While no
   * conflict is open, a derived amount up to that watermark stays resolved; a smaller amount
   * lowers the watermark (so money that vanishes and reappears is flagged again); growth beyond
   * it consumes the watermark (→ 0) and opens a new conflict for the full amount.
   * (voided_payment is per event instead: syncVoidedConflict, R13.)
   */
  private async syncConflict(
    trx: Transaction<DB>,
    tenantId: string,
    actor: AuditActor,
    c: { kind: 'overpayment' | 'credit_overdrawn'; studentId: string; invoiceId: string | null; amount: bigint },
  ): Promise<void> {
    let q = trx.selectFrom('money_conflicts').select(['id', 'amount']).where('status', '=', 'open').where('kind', '=', c.kind);
    q = c.kind === 'credit_overdrawn' ? q.where('student_id', '=', c.studentId) : q.where('invoice_id', '=', c.invoiceId);
    const open = await q.executeTakeFirst();
    const amount = formatMoney(c.amount);

    let acknowledged: { id: string; amount: bigint } | null = null;
    if (!open) {
      let w = trx.selectFrom('money_conflicts').select(['id', 'acknowledged_amount']).where('kind', '=', c.kind).where('acknowledged_amount', '>', '0');
      w = c.kind === 'credit_overdrawn' ? w.where('student_id', '=', c.studentId) : w.where('invoice_id', '=', c.invoiceId);
      const row = await w.executeTakeFirst();
      if (row?.acknowledged_amount != null) acknowledged = { id: row.id, amount: parseMoney(row.acknowledged_amount) };
    }
    if (acknowledged && c.amount <= acknowledged.amount) {
      // Already accepted by staff: stays resolved; follow the amount down so later growth is flagged.
      if (c.amount < acknowledged.amount) {
        await trx.updateTable('money_conflicts').set({ acknowledged_amount: amount }).where('id', '=', acknowledged.id).execute();
      }
      return;
    }
    if (acknowledged) {
      await trx.updateTable('money_conflicts').set({ acknowledged_amount: '0.00' }).where('id', '=', acknowledged.id).execute();
    }

    if (c.amount > 0n) {
      if (!open) {
        const id = newId();
        await trx
          .insertInto('money_conflicts')
          .values({ id, tenant_id: tenantId, student_id: c.studentId, invoice_id: c.invoiceId, kind: c.kind, amount })
          .execute();
        await this.audit.record(trx, {
          tenantId,
          ...auditActor(actor),
          action: 'money_conflict.raised',
          entity: 'money_conflict',
          entityId: id,
          data: { kind: c.kind, studentId: c.studentId, invoiceId: c.invoiceId, amount },
        });
      } else if (open.amount !== amount) {
        await trx.updateTable('money_conflicts').set({ amount }).where('id', '=', open.id).where('status', '=', 'open').execute();
      }
    } else if (open) {
      await trx
        .updateTable('money_conflicts')
        .set({ status: 'resolved', resolution: 'cleared', resolved_by: actor.type === 'staff' ? actor.id : null, resolved_at: sql<Date>`now()` })
        .where('id', '=', open.id)
        .where('status', '=', 'open')
        .execute();
      await this.audit.record(trx, {
        tenantId,
        ...auditActor(actor),
        action: 'money_conflict.resolved',
        entity: 'money_conflict',
        entityId: open.id,
        data: { kind: c.kind, studentId: c.studentId, invoiceId: c.invoiceId, resolution: 'cleared' },
      });
    }
  }

  /** Billing inputs for one student-month, read under RLS (soft-deleted students included). */
  async loadPricingSource(
    trx: Transaction<DB>,
    tenantId: string,
    studentId: string,
    month: string,
  ): Promise<{ src: PricingSource; billDay: number }> {
    const student = await trx
      .selectFrom('students')
      .select(['group_id', 'is_private', 'custom_monthly_fee', 'discount_type', 'discount_value', 'discount_is_percent'])
      .select(sql<string | null>`to_char(join_date, 'YYYY-MM-DD')`.as('join_date'))
      .where('id', '=', studentId)
      .executeTakeFirst();
    if (!student) throw new CommandRejection('not_found', 'Student not found');

    const group = student.group_id
      ? await trx
          .selectFrom('groups')
          .select(['id', 'status', 'billing_mode', 'price_per_month', 'price_per_session'])
          .where('id', '=', student.group_id)
          .executeTakeFirst()
      : undefined;
    const profile = await trx
      .selectFrom('teacher_profiles')
      .select(['half_month_threshold', 'sibling_discount_percent', 'bill_day'])
      .where('tenant_id', '=', tenantId)
      .executeTakeFirstOrThrow();
    const cal = await trx.selectFrom('billing_calendar').select('percent').where('month', '=', month).executeTakeFirst();

    return {
      billDay: profile.bill_day,
      src: {
        month,
        student: {
          joinDate: student.join_date,
          groupId: student.group_id,
          isPrivate: student.is_private,
          customMonthlyFee: student.custom_monthly_fee,
          discountType: student.discount_type,
          discountValue: student.discount_value,
          discountIsPercent: student.discount_is_percent,
        },
        group: group
          ? {
              id: group.id,
              status: group.status,
              billingMode: group.billing_mode,
              pricePerMonth: group.price_per_month,
              pricePerSession: group.price_per_session,
            }
          : null,
        profile: { halfMonthThreshold: profile.half_month_threshold, siblingDiscountPercent: profile.sibling_discount_percent },
        calendarPercent: cal ? cal.percent : 100,
      },
    };
  }

  /** Present or late attendance of the student in `month` (any group); an integer from SQL count. */
  async sessionCount(trx: Transaction<DB>, studentId: string, month: string): Promise<number> {
    const row = await trx
      .selectFrom('attendance')
      .select(sql<number>`count(*)::int`.as('n'))
      .where('student_id', '=', studentId)
      .where('status', 'in', ['present', 'late'])
      .where('date', '>=', `${month}-01`)
      .where('date', '<', `${addMonths(month, 1)}-01`)
      .executeTakeFirstOrThrow();
    return row.n;
  }
}
