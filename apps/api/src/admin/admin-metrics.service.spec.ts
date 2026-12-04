import { AdminMetricsService, cohortWeek, funnel, mrrMovements, mrrPiasters, type FunnelRow } from './admin-metrics.service';
import type { AdminReadRepo } from './admin.read';

describe('mrrPiasters', () => {
  it('sums active only: pro monthly 399 + basic annual 1990/12 (16583 piasters, rounded half-up) = 56483n', () => {
    // Note: the Task 11 brief says 55483n, but 39900 + 16583 = 56483.
    expect(mrrPiasters([
      { status: 'active', interval: 'month', priceEgp: '399.00' },
      { status: 'active', interval: 'year', priceEgp: '1990.00' },
    ])).toBe(56483n);
  });
  it('trial, past_due, suspended and cancelled contribute 0', () => {
    expect(mrrPiasters(['trial', 'past_due', 'suspended', 'cancelled'].map((status) => ({ status, interval: 'month' as const, priceEgp: '399.00' })))).toBe(0n);
  });
  it('rounds half-up: an annual price whose twelfth ends in .5 piasters rounds up', () => {
    // 1990.06 EGP = 199006 piasters; /12 = 16583.83 -> 16584. 1990.02 -> 199002/12 = 16583.5 -> 16584.
    expect(mrrPiasters([{ status: 'active', interval: 'year', priceEgp: '1990.02' }])).toBe(16584n);
    expect(mrrPiasters([{ status: 'active', interval: 'year', priceEgp: '1990.00' }])).toBe(16583n);
  });
});

describe('mrrMovements (fixture of 4 events)', () => {
  it('splits new, churned and expansion; net = new + expansion - churned', () => {
    const m = mrrMovements([
      { mrrBefore: 0n, mrrAfter: 39900n }, // trial -> pro monthly: new
      { mrrBefore: 19900n, mrrAfter: 0n }, // basic monthly suspended: churned
      { mrrBefore: 19900n, mrrAfter: 39900n }, // basic -> pro: expansion 20000
      { mrrBefore: 39900n, mrrAfter: 19900n }, // pro -> basic: contraction counted as churned 20000
    ]);
    expect(m).toEqual({ newMrr: 39900n, churnedMrr: 39900n, expansion: 20000n, net: 20000n });
  });
  it('ignores events that did not move MRR', () => {
    expect(mrrMovements([{ mrrBefore: 5n, mrrAfter: 5n }])).toEqual({ newMrr: 0n, churnedMrr: 0n, expansion: 0n, net: 0n });
  });
});

describe('funnel', () => {
  const row = (id: string, createdAt: string, milestones: string[], paid: string | null): FunnelRow => ({ tenantId: id, createdAt: new Date(createdAt), milestones, firstPaidAt: paid ? new Date(paid) : null });
  it('counts sign-ups, then each milestone, then trial-to-paid by cohort week', () => {
    const f = funnel([
      row('a', '2026-11-30T10:00:00Z', ['group_created', 'students_added', 'attendance_taken'], '2026-12-10T10:00:00Z'), // Monday
      row('b', '2026-12-06T10:00:00Z', ['group_created'], null), // Sunday: same Monday-week as a
      row('c', '2026-12-07T10:00:00Z', [], null), // next week
      row('d', '2026-12-08T10:00:00Z', ['group_created', 'family_code_shared'], '2026-12-20T10:00:00Z'),
    ]);
    expect(f.signups).toBe(4);
    expect(f.milestones.find((m) => m.key === 'group_created')!.count).toBe(3);
    expect(f.milestones.find((m) => m.key === 'students_added')!.count).toBe(1);
    expect(f.milestones.find((m) => m.key === 'family_code_shared')!.count).toBe(1);
    expect(f.milestones.map((m) => m.key)[0]).toBe('group_created');
    expect(f.paid).toBe(2);
    expect(f.trialToPaidRate).toBe(0.5);
    expect(f.cohorts).toEqual([
      { weekStart: '2026-11-30', signups: 2, paid: 1, rate: 0.5 },
      { weekStart: '2026-12-07', signups: 2, paid: 1, rate: 0.5 },
    ]);
  });
  it('cohort week follows the Cairo calendar day: Sunday 23:30 UTC is already Monday in Cairo', () => {
    expect(cohortWeek(new Date('2026-12-06T23:30:00Z'))).toBe('2026-12-07');
    expect(cohortWeek(new Date('2026-12-06T21:30:00Z'))).toBe('2026-11-30');
  });
  it('empty input is all zeros', () => expect(funnel([])).toMatchObject({ signups: 0, paid: 0, trialToPaidRate: 0, cohorts: [] }));
});

describe('AdminMetricsService', () => {
  it('mrr returns current MRR and the window movements as strings', async () => {
    const repo = {
      mrrSubscriptions: async () => [{ status: 'active', interval: 'month' as const, priceEgp: '399.00' }, { status: 'trial', interval: 'month' as const, priceEgp: '0.00' }],
      mrrEvents: async () => [{ mrrBefore: 0n, mrrAfter: 39900n }],
    } as unknown as AdminReadRepo;
    const svc = new AdminMetricsService(repo, () => new Date('2026-12-04T00:00:00Z'));
    expect(await svc.mrr({})).toMatchObject({ mrrPiasters: '39900', activeSubscriptions: 1, newMrr: '39900', churnedMrr: '0', expansion: '0', net: '39900' });
  });
});
