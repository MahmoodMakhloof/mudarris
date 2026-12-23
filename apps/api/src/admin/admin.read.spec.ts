import { mapTenantListRow, type TenantListDbRow } from './admin.read';

const base: TenantListDbRow = {
  id: 't1', slug: 's', display_name: 'T', status: 'active', created_at: new Date('2026-12-01T00:00:00Z'),
  plan_code: 'basic', plan_name: 'أساسي', plan_max_students: 120, plan_max_assistants: 1, interval: 'month', price_egp: '199.00', sub_status: 'active', trial_ends_at: null,
  current_period_end: new Date('2027-01-01T00:00:00Z'), credit_months: 0,
  active_students: '10', assistants: '1', flagged_students: '0', last_activity_at: new Date('2026-12-03T10:00:00Z'),
};

describe('mapTenantListRow', () => {
  it('maps counts (pg returns bigint strings), mrr contribution and last activity', () => {
    expect(mapTenantListRow(base)).toMatchObject({ activeStudents: 10, assistants: 1, mrrContributionPiasters: '19900', overLimit: false, lastActivityAt: '2026-12-03T10:00:00.000Z' });
  });
  it('mrr uses the same normalisation as mrrPiasters: annual / 12 half-up, active only', () => {
    expect(mapTenantListRow({ ...base, plan_code: 'basic', interval: 'year', price_egp: '1990.00' }).mrrContributionPiasters).toBe('16583');
    expect(mapTenantListRow({ ...base, interval: 'year', price_egp: '1990.02' }).mrrContributionPiasters).toBe('16584');
    for (const sub_status of ['trial', 'past_due', 'suspended', 'cancelled', null]) expect(mapTenantListRow({ ...base, sub_status }).mrrContributionPiasters).toBe('0');
  });
  it('overLimit: flagged student, students above the plan, or assistants above the plan; the 120th Basic student is fine', () => {
    expect(mapTenantListRow({ ...base, active_students: 120 }).overLimit).toBe(false);
    expect(mapTenantListRow({ ...base, active_students: 121 }).overLimit).toBe(true);
    expect(mapTenantListRow({ ...base, assistants: 2 }).overLimit).toBe(true);
    expect(mapTenantListRow({ ...base, flagged_students: '1' }).overLimit).toBe(true);
    expect(mapTenantListRow({ ...base, plan_code: 'center', plan_max_students: null, plan_max_assistants: 15, active_students: 5000, assistants: 15 }).overLimit).toBe(false);
  });
  it('a tenant with no subscription row or no activity maps to nulls and zeros', () => {
    expect(mapTenantListRow({ ...base, plan_code: null, plan_name: null, plan_max_students: null, plan_max_assistants: null, interval: null, price_egp: null, sub_status: null, last_activity_at: null })).toMatchObject({ planCode: null, mrrContributionPiasters: '0', overLimit: false, lastActivityAt: null });
  });
});
