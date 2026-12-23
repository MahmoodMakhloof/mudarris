import type { Transaction } from 'kysely';
import type { DB } from '../db/schema';
import { MemPlans } from './mem-billing.testkit';
import { SubscriptionService, type SaveOpts, type SubscriptionRepo, type SubRecord, type UsageCounter, type SummaryRow } from './subscription.service';
import { addMonthsCairo, type SubState } from './subscription-machine';

const T = '11111111-1111-4111-8111-111111111111';
const trx = {} as Transaction<DB>;
const NOW = new Date('2026-12-04T10:00:00Z');

class MemRepo implements SubscriptionRepo {
  rec: SubRecord | null;
  tenantStatus = '';
  summary: SummaryRow | null = null;
  events: { type: string; payload: Record<string, unknown> }[] = [];
  constructor(state: Partial<SubState> = {}) {
    this.rec = {
      id: 'sub1',
      priceEgp: '0.00',
      state: {
        status: 'trial', planCode: 'pro', interval: 'month', trialEndsAt: new Date('2027-01-04T22:00:00Z'),
        currentPeriodEnd: null, pastDueSince: null, autoRenew: true, cancelAtPeriodEnd: false, creditMonths: 0,
        paymentMethod: null, ...state,
      },
    };
  }
  lockLog: string[] = [];
  async lockSeq() { this.lockLog.push('seq'); }
  async load(_t?: unknown, _tenant?: string, lock = true) { this.lockLog.push(lock ? 'sub_for_update' : 'sub_read'); return this.rec; }
  get price() { return this.rec!.priceEgp; }
  async save(_t: unknown, _tenant: string, state: SubState, opts: SaveOpts = {}) {
    this.rec = { id: 'sub1', state, priceEgp: opts.priceEgp ?? this.rec!.priceEgp };
  }
  async setTenantStatus(_t: unknown, _tenant: string, status: string) { this.tenantStatus = status; }
  async writeSummary(_t: unknown, _tenant: string, row: SummaryRow) { this.summary = row; }
  async addEvent(_t: unknown, _tenant: string, type: string, payload: Record<string, unknown>) { this.events.push({ type, payload }); }
  async scheduledChange() {
    const last = [...this.events].reverse().find((e) => e.type.startsWith('plan_change_'));
    return last && last.type === 'plan_change_scheduled' ? (last.payload as { planCode: string; interval: 'month' | 'year' }) : null;
  }
}
const usage = (students: number, assistants = 0): UsageCounter => ({ count: async () => ({ students, assistants }) });
const svc = (repo: MemRepo, u: UsageCounter = usage(10), plans = new MemPlans()) => new SubscriptionService(repo, u, plans, () => NOW);

describe('SubscriptionService lock order', () => {
  it('writers take the tenant seq lock before the subscription row lock; getForTenant never locks', async () => {
    const repo = new MemRepo();
    await svc(repo).applyPayment(trx, T, { planCode: 'basic', interval: 'month', amountEgp: '199.00', paidAt: NOW });
    expect(repo.lockLog.slice(0, 2)).toEqual(['seq', 'sub_for_update']);
    expect(repo.lockLog.indexOf('seq')).toBeLessThan(repo.lockLog.indexOf('sub_for_update'));
    const r2 = new MemRepo({ status: 'active', currentPeriodEnd: new Date('2027-01-04T10:00:00Z') });
    await svc(r2).getForTenant(trx, T);
    expect(r2.lockLog).toEqual(['sub_read']);
    const r3 = new MemRepo({ status: 'active', currentPeriodEnd: NOW });
    await svc(r3).markRenewalFailed(trx, T, NOW);
    expect(r3.lockLog[0]).toBe('seq');
    expect(r3.lockLog[1]).toBe('sub_for_update');
  });
});

describe('SubscriptionService duplicate-period payment (final I3)', () => {
  it('a second payment for an already-covered period extends and raises admin_alert duplicate_period_payment', async () => {
    const end = new Date('2027-01-03T10:00:00Z'); // ~30 days after NOW: the first payment already covered it
    const repo = new MemRepo({ status: 'active', planCode: 'basic', currentPeriodEnd: end });
    const s = await svc(repo).applyPayment(trx, T, { planCode: 'basic', interval: 'month', amountEgp: '199.00', paidAt: NOW });
    expect(s.currentPeriodEnd).toEqual(addMonthsCairo(end, 1));
    expect(repo.events.find((e) => e.type === 'admin_alert')?.payload).toMatchObject({ reason: 'duplicate_period_payment' });
  });
  it('a normal renewal inside the 4-day horizon raises no alert', async () => {
    const repo = new MemRepo({ status: 'active', planCode: 'basic', currentPeriodEnd: new Date('2026-12-06T10:00:00Z') });
    await svc(repo).applyPayment(trx, T, { planCode: 'basic', interval: 'month', amountEgp: '199.00', paidAt: NOW });
    expect(repo.events.some((e) => e.type === 'admin_alert')).toBe(false);
  });
});

describe('SubscriptionService', () => {
  it('applyPayment activates, mirrors tenant status and summary, logs an event', async () => {
    const repo = new MemRepo();
    const s = await svc(repo).applyPayment(trx, T, { planCode: 'basic', interval: 'month', amountEgp: '199.00', paidAt: NOW });
    expect(s.status).toBe('active');
    expect(repo.rec!.state.currentPeriodEnd).toEqual(addMonthsCairo(NOW, 1));
    expect(repo.tenantStatus).toBe('active');
    expect(repo.summary).toMatchObject({ planCode: 'basic', status: 'active', activeStudents: 10, maxStudents: 120, maxAssistants: 1 });
    expect(repo.events.map((e) => e.type)).toContain('payment_applied');
  });

  it('markRenewalFailed twice keeps the first pastDueSince', async () => {
    const repo = new MemRepo({ status: 'active', currentPeriodEnd: NOW });
    const first = new Date('2026-12-04T10:00:00Z');
    await new SubscriptionService(repo, usage(1), new MemPlans(), () => first).markRenewalFailed(trx, T, first);
    await svc(repo).markRenewalFailed(trx, T, new Date('2026-12-07T10:00:00Z'));
    expect(repo.rec!.state.status).toBe('past_due');
    expect(repo.rec!.state.pastDueSince).toEqual(first);
    expect(repo.tenantStatus).toBe('past_due');
  });

  it('suspend and restore', async () => {
    const repo = new MemRepo({ status: 'past_due', pastDueSince: new Date('2026-12-01T00:00:00Z'), currentPeriodEnd: new Date('2026-11-30T00:00:00Z') });
    await svc(repo).suspend(trx, T, 'dunning');
    expect(repo.tenantStatus).toBe('suspended');
    expect(repo.rec!.state.pastDueSince).toEqual(new Date('2026-12-01T00:00:00Z'));
    expect(repo.events.at(-1)).toMatchObject({ type: 'suspended', payload: { reason: 'dunning' } });
    await svc(repo).restore(trx, T);
    expect(repo.rec!.state.status).toBe('past_due');
    expect(repo.rec!.state.pastDueSince).toEqual(NOW); // fresh grace, not the old 2026-12-01
  });

  it('restore returns to active while the period is still running', async () => {
    const repo = new MemRepo({ status: 'suspended', currentPeriodEnd: new Date('2027-01-01T00:00:00Z') });
    await svc(repo).restore(trx, T);
    expect(repo.rec!.state.status).toBe('active');
  });

  describe('changePlanAtPeriodEnd', () => {
    const active: Partial<SubState> = { status: 'active', planCode: 'pro', currentPeriodEnd: new Date('2027-01-01T00:00:00Z') };
    it('rejects a downgrade to basic with 130 active students', async () => {
      const repo = new MemRepo(active);
      await expect(svc(repo, usage(130)).changePlanAtPeriodEnd(trx, T, { planCode: 'basic', interval: 'month' }))
        .rejects.toMatchObject({ response: { code: 'downgrade_over_limit' } });
      expect(await repo.scheduledChange()).toBeNull();
    });
    it('rejects over the assistant limit', async () => {
      await expect(svc(new MemRepo(active), usage(10, 2)).changePlanAtPeriodEnd(trx, T, { planCode: 'basic', interval: 'month' }))
        .rejects.toMatchObject({ response: { code: 'downgrade_over_limit' } });
    });
    it('accepts exactly 120 students and stores, not applies, the downgrade', async () => {
      const repo = new MemRepo(active);
      await svc(repo, usage(120, 1)).changePlanAtPeriodEnd(trx, T, { planCode: 'basic', interval: 'month' });
      expect(repo.rec!.state.planCode).toBe('pro');
      expect(await repo.scheduledChange()).toEqual({ planCode: 'basic', interval: 'month' });
    });
    it('a payment clears the scheduled change', async () => {
      const repo = new MemRepo(active);
      await svc(repo, usage(10)).changePlanAtPeriodEnd(trx, T, { planCode: 'basic', interval: 'month' });
      await svc(repo).applyPayment(trx, T, { planCode: 'basic', interval: 'month', amountEgp: '199.00', paidAt: NOW });
      expect(await repo.scheduledChange()).toBeNull();
    });
    it('an upgrade is refused here (it needs a payment)', async () => {
      const repo = new MemRepo({ ...active, planCode: 'basic' });
      await expect(svc(repo).changePlanAtPeriodEnd(trx, T, { planCode: 'pro', interval: 'month' }))
        .rejects.toMatchObject({ response: { code: 'upgrade_requires_payment' } });
    });
  });

  it('upgrade is immediate and extends from the paid end (no forfeited days, no duplicate alert)', async () => {
    const end = new Date('2026-12-20T00:00:00Z');
    const repo = new MemRepo({ status: 'active', planCode: 'basic', currentPeriodEnd: end });
    const s = await svc(repo).applyPayment(trx, T, { planCode: 'pro', interval: 'month', amountEgp: '399.00', paidAt: NOW, kind: 'upgrade' });
    expect(s.planCode).toBe('pro');
    expect(s.currentPeriodEnd).toEqual(addMonthsCairo(end, 1));
    expect(repo.events.some((e) => e.type === 'admin_alert')).toBe(false);
  });

  it('setAutoRenew, cancelAtPeriodEnd, resume', async () => {
    const repo = new MemRepo({ status: 'active', currentPeriodEnd: new Date('2027-01-01T00:00:00Z') });
    const s = svc(repo);
    await s.setAutoRenew(trx, T, false);
    expect(repo.rec!.state.autoRenew).toBe(false);
    await s.cancelAtPeriodEnd(trx, T);
    expect(repo.rec!.state.cancelAtPeriodEnd).toBe(true);
    await s.resume(trx, T);
    expect(repo.rec!.state.cancelAtPeriodEnd).toBe(false);
  });

  it('applyCredit extends an active period, banks credit otherwise', async () => {
    const end = new Date('2027-01-01T10:00:00Z');
    const a = new MemRepo({ status: 'active', currentPeriodEnd: end });
    await svc(a).applyCredit(trx, T, 1);
    expect(a.rec!.state.currentPeriodEnd).toEqual(addMonthsCairo(end, 1));
    const t = new MemRepo();
    await svc(t).applyCredit(trx, T, 2);
    expect(t.rec!.state.creditMonths).toBe(2);
  });

  it('suspending an unpaid trial keeps price 0.00; only a payment writes the price snapshot', async () => {
    const repo = new MemRepo();
    await svc(repo).suspend(trx, T, 'trial_expired');
    expect(repo.price).toBe('0.00');
    // What was paid, not the list price: an admin may have changed the price while the checkout was open.
    const plans = new MemPlans();
    await svc(repo, usage(1), plans).applyPayment(trx, T, { planCode: 'pro', interval: 'month', amountEgp: '123.00', paidAt: NOW });
    expect(repo.price).toBe('123.00');
    // list price changes later: other writes keep the snapshot
    plans.set('pro', { priceMonthEgp: '999.00' });
    await svc(repo, usage(1), plans).setAutoRenew(trx, T, false);
    await svc(repo).suspend(trx, T, 'x');
    expect(repo.price).toBe('123.00');
  });

  it('a late renewal failure for an already-renewed period is a no-op', async () => {
    const repo = new MemRepo({ status: 'active', currentPeriodEnd: new Date('2027-01-04T10:00:00Z') });
    const before = repo.events.length;
    const s = await svc(repo).markRenewalFailed(trx, T, NOW);
    expect(s.status).toBe('active');
    expect(repo.rec!.state.pastDueSince).toBeNull();
    expect(repo.events.length).toBe(before);
    expect(repo.tenantStatus).toBe('');
  });

  it('markRenewalFailed on a suspended subscription writes nothing', async () => {
    const repo = new MemRepo({ status: 'suspended' });
    await svc(repo).markRenewalFailed(trx, T, NOW);
    expect(repo.events).toHaveLength(0);
  });

  it('status guards', async () => {
    const cancelled = new MemRepo({ status: 'cancelled' });
    expect((await svc(cancelled).suspend(trx, T, 'x')).status).toBe('cancelled');
    await expect(svc(cancelled).applyCredit(trx, T, 1)).rejects.toMatchObject({ status: 409 });
    await expect(svc(new MemRepo()).cancelAtPeriodEnd(trx, T)).rejects.toMatchObject({ status: 409 });
    const a = new MemRepo({ status: 'active', currentPeriodEnd: new Date('2027-01-01T00:00:00Z') });
    await svc(a).resume(trx, T);
    expect(a.events).toHaveLength(0);
    expect((await svc(a).restore(trx, T)).status).toBe('active');
    expect(a.events).toHaveLength(0);
  });

  it('getForTenant throws not found without a subscription', async () => {
    const repo = new MemRepo();
    repo.rec = null;
    await expect(svc(repo).getForTenant(trx, T)).rejects.toMatchObject({ status: 404 });
  });
});

describe('MRR movement events (admin metrics)', () => {
  it('records mrrBefore/mrrAfter only when a change moves MRR: trial->active new, active->suspended churn, renewal none', async () => {
    const repo = new MemRepo();
    const plans = new MemPlans();
    const svc = new SubscriptionService(repo, usage(10), plans, () => NOW);
    await svc.applyPayment(trx, T, { planCode: 'pro', interval: 'month', amountEgp: '399.00', paidAt: NOW });
    expect(repo.events.at(-1)!.payload).toMatchObject({ mrrBefore: '0', mrrAfter: '39900' });
    // The list price moves nobody's revenue until they pay it.
    plans.set('pro', { priceMonthEgp: '450.00' });
    await svc.applyPayment(trx, T, { planCode: 'pro', interval: 'month', amountEgp: '399.00', paidAt: NOW });
    expect(repo.events.at(-1)!.payload).not.toHaveProperty('mrrAfter');
    await svc.suspend(trx, T, 'x');
    expect(repo.events.at(-1)!.payload).toMatchObject({ mrrBefore: '39900', mrrAfter: '0' });
  });
});
