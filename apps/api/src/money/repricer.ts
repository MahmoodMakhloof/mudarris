import { Injectable } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { AuditService } from '../audit/audit.service';
import { canonicalJson } from '../common/canonical-json';
import { addMonths } from '../common/dates';
import { newId } from '../common/ids';
import { formatMoney, parseMoney } from '../common/money';
import type { DB, InvoiceAdjustmentsTable } from '../db/schema';
import { type AuditActor, auditActor, InvoiceLedger, type InvoiceMoney, moneyOf } from './invoice-ledger.service';
import { invoiceId } from './money-ids';
import { MIN_MONEY_MONTH, tenantCurrentMonth } from './money.helpers';
import { computeInvoiceAmount, dueDay, effectivePricingKey, type PricingInputs, type PricingSource, pricingInputsFor, unbillablePricing } from './pricing';

export type RepriceReason = Exclude<InvoiceAdjustmentsTable['reason'], 'manual'>;

export interface RepriceOutcome {
  /** Unpaid invoices whose amounts were rewritten in place. */
  repriced: string[];
  /** Invoices with money on them that got a new open proposal. */
  proposed: string[];
  /** Unpaid invoices cancelled as `holiday` (calendar month at 0%). */
  cancelled: string[];
  /** `holiday`/`no_sessions`-cancelled invoices billable again. */
  restored: string[];
}

const actorId = (a: AuditActor): string | null => (a.type === 'staff' ? a.id : null);
const net = (a: { gross: string; discount: string }): bigint => parseMoney(a.gross) - parseMoney(a.discount);

/**
 * Re-applies the current billing rules to existing invoices (spec: repricing). An invoice with
 * nothing collected is rewritten in place; one with money on it keeps its amount and gets an
 * `invoice_adjustments` proposal the staff confirm or dismiss. Student, group and tenant
 * repricing cover the invoices of the tenant's current month and later; repriceMonth one month.
 * Runs inside the caller's SyncWriter transaction (R6), usually an after-apply hook.
 */
@Injectable()
export class Repricer {
  constructor(
    private readonly ledger: InvoiceLedger,
    private readonly audit: AuditService,
  ) {}

  async repriceStudent(trx: Transaction<DB>, tenantId: string, studentId: string, reason: RepriceReason, actor: AuditActor): Promise<RepriceOutcome> {
    const from = await tenantCurrentMonth(trx);
    const rows = await trx.selectFrom('invoices').select('id').where('student_id', '=', studentId).where('month', '>=', from).orderBy('month').execute();
    return this.repriceAll(trx, tenantId, rows, reason, actor);
  }

  /** Invoices billed to the group plus those of its current students (a student may have moved in). */
  async repriceGroup(trx: Transaction<DB>, tenantId: string, groupId: string, reason: RepriceReason, actor: AuditActor): Promise<RepriceOutcome> {
    const from = await tenantCurrentMonth(trx);
    const rows = await trx
      .selectFrom('invoices')
      .select('id')
      .where('month', '>=', from)
      .where((eb) => eb.or([eb('group_id', '=', groupId), eb('student_id', 'in', eb.selectFrom('students').select('id').where('group_id', '=', groupId))]))
      .orderBy('student_id')
      .orderBy('month')
      .execute();
    return this.repriceAll(trx, tenantId, rows, reason, actor);
  }

  async repriceTenant(trx: Transaction<DB>, tenantId: string, reason: RepriceReason, actor: AuditActor): Promise<RepriceOutcome> {
    const from = await tenantCurrentMonth(trx);
    const rows = await trx.selectFrom('invoices').select('id').where('month', '>=', from).orderBy('student_id').orderBy('month').execute();
    return this.repriceAll(trx, tenantId, rows, reason, actor);
  }

  /**
   * A new bill day: the months still open, from this one on, are asked for by it. The amounts stay, so nothing is audited but the
   * setting itself.
   */
  async redateTenant(trx: Transaction<DB>, tenantId: string): Promise<void> {
    const from = await tenantCurrentMonth(trx);
    const { bill_day } = await trx.selectFrom('teacher_profiles').select('bill_day').where('tenant_id', '=', tenantId).executeTakeFirstOrThrow();
    const rows = await trx
      .selectFrom('invoices as i')
      .innerJoin('students as s', 's.id', 'i.student_id')
      .select(['i.id', 'i.month', 'i.mode'])
      .select(sql<string | null>`to_char(s.join_date, 'YYYY-MM-DD')`.as('join_date'))
      .where('i.month', '>=', from)
      .where('i.status', 'in', ['pending', 'partial'])
      .execute();
    if (rows.length === 0) return;
    const issued = rows.map((r) => `${r.month}-${String(bill_day).padStart(2, '0')}`);
    const due = rows.map((r) => dueDay(r.month, bill_day, r.mode, r.join_date));
    await sql`
      update invoices i set issued_on = x.issued, due_on = x.due
      from unnest(${rows.map((r) => r.id)}::uuid[], ${issued}::date[], ${due}::date[]) as x(id, issued, due)
      where i.id = x.id and (i.issued_on, i.due_on) is distinct from (x.issued, x.due)`.execute(trx);
  }

  /** Exactly `month`, whatever the window (billing calendar changes). */
  async repriceMonth(trx: Transaction<DB>, tenantId: string, month: string, reason: RepriceReason, actor: AuditActor): Promise<RepriceOutcome> {
    const rows = await trx.selectFrom('invoices').select('id').where('month', '=', month).orderBy('student_id').execute();
    return this.repriceAll(trx, tenantId, rows, reason, actor);
  }

  /**
   * After an attendance mark/clear of `studentId` in `month` (Task 8). Runs when the student
   * bills per session now (pricing mode, so a private custom fee stays monthly) or the month's
   * invoice is per-session; a monthly student's attendance never touches money.
   * - No invoice: created (origin 'attendance') once the month has >= 1 present/late session.
   * - Current month or later: the invoice is repriced like any rule change, except that
   *   attendance never opens a proposal by itself (an open one is refreshed to the new count)
   *   and an unpaid invoice down to 0 sessions is cancelled `no_sessions` (restored later).
   * - An earlier month: counted at the invoice's own pricing snapshot, never the current rules
   *   (repricing windows never reach the past); its proposals are left alone.
   * Null when the class changes no money.
   */
  async refreshSessions(trx: Transaction<DB>, tenantId: string, studentId: string, month: string, actor: AuditActor): Promise<RepriceOutcome | null> {
    const out: RepriceOutcome = { repriced: [], proposed: [], cancelled: [], restored: [] };
    const id = invoiceId(studentId, month);
    const inv = await trx.selectFrom('invoices').select('mode').where('id', '=', id).executeTakeFirst();
    const perSessionNow = async () => pricingInputsFor((await this.ledger.loadPricingSource(trx, tenantId, studentId, month)).src)?.mode === 'per_session';

    if (!inv) {
      // R11: attendance creates invoices only inside the money window (2020-01 .. current + 2).
      if (month < MIN_MONEY_MONTH || month > addMonths(await tenantCurrentMonth(trx), 2) || !(await perSessionNow())) return null;
      await this.ledger.ensureInvoice(trx, tenantId, studentId, month, 'attendance', { skipEmptySessions: true, actor });
      return out;
    }
    const past = month < (await tenantCurrentMonth(trx));
    if (inv.mode !== 'per_session' && (past || !(await perSessionNow()))) return null;
    await this.repriceInvoice(trx, tenantId, id, 'attendance', actor, out, { attendance: true, snapshot: past });
    return out;
  }

  private async repriceAll(trx: Transaction<DB>, tenantId: string, rows: { id: string }[], reason: RepriceReason, actor: AuditActor): Promise<RepriceOutcome> {
    const out: RepriceOutcome = { repriced: [], proposed: [], cancelled: [], restored: [] };
    for (const { id } of rows) await this.repriceInvoice(trx, tenantId, id, reason, actor, out);
    return out;
  }

  /**
   * `opts.attendance`: triggered by attendance (refreshSessions), see there. `opts.snapshot`:
   * price at the invoice's own (per-session) snapshot instead of the current rules.
   */
  private async repriceInvoice(
    trx: Transaction<DB>,
    tenantId: string,
    id: string,
    reason: RepriceReason | 'attendance',
    actor: AuditActor,
    out: RepriceOutcome,
    opts: { attendance?: boolean; snapshot?: boolean } = {},
  ): Promise<void> {
    const inv = await trx
      .selectFrom('invoices')
      .select(['id', 'student_id', 'month', 'mode', 'group_id', 'session_count', 'pricing', 'gross', 'discount', 'adjustments_total', 'net', 'collected', 'status', 'cancel_reason'])
      .where('id', '=', id)
      .forUpdate()
      .executeTakeFirstOrThrow();
    const { src, billDay } = await this.ledger.loadPricingSource(trx, tenantId, inv.student_id, inv.month);
    const due = (p: PricingInputs) => ({ due_on: dueDay(inv.month, billDay, p.mode, src.student.joinDate) });
    const fresh = opts.snapshot ? (inv.pricing as PricingInputs) : pricingInputsFor(src);
    const countFor = async (p: PricingInputs | null) => (p?.mode === 'per_session' ? this.ledger.sessionCount(trx, inv.student_id, inv.month, p.absences) : null);
    const count = await countFor(fresh);
    const freshAmount = fresh ? computeInvoiceAmount(fresh, count ?? 0) : null;
    const before = moneyOf(inv);
    const base = { studentId: inv.student_id, month: inv.month, reason };
    // R10: repricing never rejects the triggering edit. invoices.net = gross - discount +
    // adjustments_total must stay >= 0 (CHECK), so an amount that would break it with the
    // invoice's manual adjustments is never written in place: the teacher decides via a proposal.
    const adjustments = parseMoney(inv.adjustments_total);
    const fits = (a: { gross: string; discount: string }): boolean => net(a) + adjustments >= 0n;

    // Cancelled: only a holiday / no-sessions cancellation comes back, when the month bills again.
    if (inv.status === 'cancelled') {
      if ((inv.cancel_reason === 'holiday' || inv.cancel_reason === 'no_sessions') && fresh && freshAmount && parseMoney(freshAmount.net) > 0n && fits(freshAmount)) {
        await this.writePricing(trx, id, fresh, freshAmount, count, { ...due(fresh), cancelled_at: null, cancel_reason: null, status: 'pending' });
        const { after } = await this.ledger.recompute(trx, tenantId, id, actor);
        await this.record(trx, tenantId, actor, 'invoice.uncancelled', 'invoice', id, { ...base, cancelReason: inv.cancel_reason, before, after });
        out.restored.push(id);
      }
      return;
    }

    // Attendance took an unpaid per-session invoice down to 0 sessions: nothing to bill, unless an extra is still owed on it.
    if (opts.attendance && adjustments <= 0n && parseMoney(inv.collected) === 0n && inv.mode === 'per_session' && fresh?.mode === 'per_session' && count === 0) {
      await trx.updateTable('invoices').set({ cancelled_at: new Date(), cancel_reason: 'no_sessions', status: 'cancelled', session_count: 0 }).where('id', '=', id).execute();
      await this.supersedeOpen(trx, id, actor);
      const { after } = await this.ledger.recompute(trx, tenantId, id, actor);
      await this.record(trx, tenantId, actor, 'invoice.cancelled', 'invoice', id, { ...base, cancelReason: 'no_sessions', sessionCount: 0, before, after });
      out.cancelled.push(id);
      return;
    }

    // Unpaid (including fully voided by a reopen): rewrite in place, no proposal, unless the new
    // amount would take the net below zero with the manual adjustments (then: proposal, below).
    if (parseMoney(inv.collected) === 0n && (!freshAmount || fits(freshAmount))) {
      let action: 'invoice.cancelled' | 'invoice.repriced' | null = null;
      // Only a 0% calendar month is a holiday; an otherwise unbillable invoice is left alone.
      const holiday = !fresh && reason === 'calendar_changed' && src.calendarPercent === 0;
      if (holiday && adjustments > 0n) {
        // An extra is owed whatever the month is: only the month's own amount goes.
        await this.writePricing(trx, id, unbillablePricing(src), { gross: '0.00', discount: '0.00' }, null);
        if (inv.gross !== '0.00' || inv.discount !== '0.00') {
          action = 'invoice.repriced';
          out.repriced.push(id);
        }
      } else if (holiday) {
        await trx.updateTable('invoices').set({ cancelled_at: new Date(), cancel_reason: 'holiday', status: 'cancelled' }).where('id', '=', id).execute();
        action = 'invoice.cancelled';
        out.cancelled.push(id);
      } else if (fresh && freshAmount) {
        const sessionCount = fresh.mode === 'per_session' ? count : null;
        const changed =
          inv.mode !== fresh.mode ||
          inv.group_id !== fresh.groupId ||
          inv.session_count !== sessionCount ||
          inv.gross !== freshAmount.gross ||
          inv.discount !== freshAmount.discount ||
          canonicalJson(inv.pricing) !== canonicalJson(fresh);
        if (changed) {
          await this.writePricing(trx, id, fresh, freshAmount, count, opts.snapshot ? {} : due(fresh));
          // A snapshot-only refresh (e.g. a sibling percent nobody here uses) is not a repricing.
          if (inv.gross !== freshAmount.gross || inv.discount !== freshAmount.discount) {
            action = 'invoice.repriced';
            out.repriced.push(id);
          }
        }
      }
      // A past month refreshed by attendance (snapshot) leaves its proposals alone.
      if (!opts.snapshot) await this.supersedeOpen(trx, id, actor);
      const { after } = await this.ledger.recompute(trx, tenantId, id, actor);
      if (action === 'invoice.cancelled') await this.record(trx, tenantId, actor, action, 'invoice', id, { ...base, cancelReason: 'holiday', before, after });
      if (action === 'invoice.repriced') await this.record(trx, tenantId, actor, action, 'invoice', id, { ...base, before, after });
      return;
    }

    // Money on it (or an in-place rewrite that would go negative): the amount it was billed at
    // stays (a per-session count still follows attendance, when the net stays >= 0).
    let kept = { gross: inv.gross, discount: inv.discount };
    let keptCount: number | null = null;
    let keptRepriced = false;
    if (inv.mode === 'per_session') {
      // By what it was billed at: its own rules say whether a missed class counts.
      const billed = inv.pricing as PricingInputs;
      keptCount = fresh?.mode === 'per_session' && !!fresh.absences === !!billed.absences ? count : await countFor({ ...billed, mode: 'per_session' });
      kept = computeInvoiceAmount(billed, keptCount ?? 0);
      if (!fits(kept)) kept = { gross: inv.gross, discount: inv.discount };
      else if (kept.gross !== inv.gross || kept.discount !== inv.discount || inv.session_count !== keptCount) {
        await trx.updateTable('invoices').set({ gross: kept.gross, discount: kept.discount, session_count: keptCount }).where('id', '=', id).execute();
        keptRepriced = kept.gross !== inv.gross || kept.discount !== inv.discount;
      }
    }
    await this.propose(trx, tenantId, inv, fresh, freshAmount, kept, count ?? keptCount, src, reason, actor, out, opts);
    const { after } = await this.ledger.recompute(trx, tenantId, id, actor);
    // Carried from Task 7 review: the kept-amount (count) rewrite of a paid invoice is audited.
    if (keptRepriced) {
      await this.record(trx, tenantId, actor, 'invoice.repriced', 'invoice', id, { ...base, kept: true, sessionCount: keptCount, before, after });
      out.repriced.push(id);
    }
  }

  /**
   * The proposal step for an invoice with money on it (`kept` = what it stays billed at).
   *
   * Ruling R11: when both the invoice and the current rules are per-session, the proposal is keyed
   * on PRICING (unit price + discount rules), not on the amount delta: a snapshot that differs
   * from the rules always has an open proposal, even at 0 sessions (delta 0), and attendance keeps
   * it at the current count. A dismissal suppresses re-proposing that same pricing. Otherwise
   * (monthly, or a mode switch) the proposal is keyed on the net delta as before, and attendance
   * only refreshes an open one. A past month refreshed by attendance (snapshot) is left alone.
   */
  private async propose(
    trx: Transaction<DB>,
    tenantId: string,
    inv: { id: string; student_id: string; month: string; mode: string; pricing: unknown; gross: string; discount: string; net: string; collected: string; status: InvoiceMoney['status'] },
    fresh: PricingInputs | null,
    freshAmount: { gross: string; discount: string } | null,
    kept: { gross: string; discount: string },
    count: number | null,
    src: PricingSource,
    reason: RepriceReason | 'attendance',
    actor: AuditActor,
    out: RepriceOutcome,
    opts: { attendance?: boolean; snapshot?: boolean },
  ): Promise<void> {
    if (opts.attendance && opts.snapshot) return;
    const id = inv.id;
    const perSessionKeyed = inv.mode === 'per_session' && fresh?.mode === 'per_session';
    const rulesKey = (p: unknown): string | null => (p ? effectivePricingKey(p as PricingInputs) : null);
    const target = freshAmount ?? { gross: '0.00', discount: '0.00' };
    const delta = net(target) - net(kept);
    const open = await trx
      .selectFrom('invoice_adjustments')
      .select(['id', 'proposed_gross', 'proposed_discount', 'proposed_pricing', 'reason'])
      .where('invoice_id', '=', id)
      .where('status', '=', 'proposed')
      .forUpdate()
      .executeTakeFirst();
    type Proposal = { proposed_gross: string | null; proposed_discount: string | null; proposed_pricing: unknown };
    const sameAmount = (a: Proposal | undefined) => !!a && a.proposed_gross === target.gross && a.proposed_discount === target.discount;
    const samePricing = (a: Proposal | undefined) => !!a && rulesKey(a.proposed_pricing) === rulesKey(fresh);

    const needed = perSessionKeyed ? rulesKey(inv.pricing) !== rulesKey(fresh) : delta !== 0n;
    if (!needed) {
      await this.supersedeOpen(trx, id, actor);
      return;
    }
    if (sameAmount(open) && (!perSessionKeyed || samePricing(open))) return;
    // Attendance is not a rule change: outside the per-session keying it only refreshes an open proposal.
    if (opts.attendance && !perSessionKeyed && !open) return;

    // Refreshing the open proposal of the same pricing to a new count is never suppressed.
    const refreshing = perSessionKeyed ? samePricing(open) : !!open && !!opts.attendance;
    let suppressed = false;
    if (!refreshing) {
      const dismissed = await trx
        .selectFrom('invoice_adjustments')
        .select(['proposed_gross', 'proposed_discount', 'proposed_pricing'])
        .where('invoice_id', '=', id)
        .where('kind', '=', 'rules')
        .where('status', '=', 'dismissed')
        .orderBy('decided_at', 'desc')
        .orderBy('created_at', 'desc')
        .limit(1)
        .executeTakeFirst();
      // A dismissal is not re-proposed: the staff already said no to exactly this pricing/amount.
      suppressed = perSessionKeyed ? samePricing(dismissed) : sameAmount(dismissed);
    }
    await this.supersedeOpen(trx, id, actor);
    if (suppressed) return;

    const adjId = newId();
    const proposedPricing = fresh ?? unbillablePricing(src);
    // An attendance-triggered proposal keeps the reason of the one it replaces.
    const proposalReason: RepriceReason = reason !== 'attendance' ? reason : open ? (open.reason as RepriceReason) : 'rules_changed';
    await trx
      .insertInto('invoice_adjustments')
      .values({
        id: adjId,
        tenant_id: tenantId,
        invoice_id: id,
        student_id: inv.student_id,
        month: inv.month,
        kind: 'rules',
        delta: formatMoney(delta),
        proposed_pricing: JSON.stringify(proposedPricing),
        proposed_gross: target.gross,
        proposed_discount: target.discount,
        reason: proposalReason,
        note: null,
        status: 'proposed',
        created_by: actorId(actor),
      })
      .execute();
    await this.record(trx, tenantId, actor, 'adjustment.proposed', 'invoice_adjustment', adjId, {
      studentId: inv.student_id,
      month: inv.month,
      reason,
      invoiceId: id,
      delta: formatMoney(delta),
      sessionCount: count,
      kept,
      proposed: { gross: target.gross, discount: target.discount, net: formatMoney(net(target)) },
      before: moneyOf(inv),
    });
    out.proposed.push(id);
  }

  /** Writes a pricing snapshot and its amounts (plus any extra columns) onto the invoice. */
  private async writePricing(
    trx: Transaction<DB>,
    id: string,
    p: PricingInputs,
    amount: { gross: string; discount: string },
    count: number | null,
    extra: { due_on?: string; cancelled_at?: null; cancel_reason?: null; status?: 'pending' } = {},
  ): Promise<void> {
    await trx
      .updateTable('invoices')
      .set({
        pricing: JSON.stringify(p),
        gross: amount.gross,
        discount: amount.discount,
        mode: p.mode,
        group_id: p.groupId,
        session_count: p.mode === 'per_session' ? count : null,
        ...extra,
      })
      .where('id', '=', id)
      .execute();
  }

  /** The invoice's open proposal (if any) no longer applies. */
  private async supersedeOpen(trx: Transaction<DB>, invoiceId: string, actor: AuditActor): Promise<void> {
    await trx
      .updateTable('invoice_adjustments')
      .set({ status: 'superseded', decided_by: actorId(actor), decided_at: sql<Date>`now()` })
      .where('invoice_id', '=', invoiceId)
      .where('status', '=', 'proposed')
      .execute();
  }

  private async record(
    trx: Transaction<DB>,
    tenantId: string,
    actor: AuditActor,
    action: 'invoice.uncancelled' | 'invoice.cancelled' | 'invoice.repriced' | 'adjustment.proposed',
    entity: string,
    entityId: string,
    data: object,
  ): Promise<void> {
    await this.audit.record(trx, { tenantId, ...auditActor(actor), action, entity, entityId, data });
  }
}
