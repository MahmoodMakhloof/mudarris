import { studentView } from './student.view';

const base = {
  id: 's1', name: 'سلمى', card_code: 'ABCDEFGH', phone: null, parent_name: null, parent_phone: null, group_id: null,
  discount_type: 'none', discount_value: '0', discount_is_percent: true, exemption_reason: null, family_id: null, is_private: false,
  custom_monthly_fee: null, private_schedule: null, status: 'active', notes: null, deleted_at: null, join_date: '2026-12-01',
  over_limit_at: null, updated_at: new Date('2026-12-02T10:00:00.000Z'),
} as unknown as Parameters<typeof studentView>[0];

describe('studentView overLimitAt', () => {
  it('is null for a student inside the plan', () => {
    expect(studentView(base).overLimitAt).toBeNull();
  });
  it('is the ISO instant for a student flagged past the limit', () => {
    const v = studentView({ ...base, over_limit_at: new Date('2026-12-03T08:00:00.000Z') } as typeof base);
    expect(v.overLimitAt).toBe('2026-12-03T08:00:00.000Z');
  });
});
