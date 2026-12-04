import { parseMoney } from '../common/money';
import { PLANS, planPrice, TRIAL_DAYS } from './plans';

describe('plans', () => {
  it('prices', () => {
    expect(planPrice('basic', 'month')).toBe('199.00');
    expect(planPrice('pro', 'year')).toBe('3990.00');
    expect(planPrice('center', 'year')).toBe('6990.00');
  });
  it('limits', () => {
    expect(PLANS.center.maxStudents).toBeNull();
    expect([PLANS.basic.maxStudents, PLANS.basic.maxAssistants]).toEqual([120, 1]);
    expect([PLANS.pro.maxStudents, PLANS.pro.maxAssistants]).toEqual([400, 5]);
    expect(PLANS.center.maxAssistants).toBe(15);
  });
  it('trial is 30 days', () => expect(TRIAL_DAYS).toBe(30));
  it('year price is 10 x month for every plan', () => {
    for (const p of Object.values(PLANS)) expect(parseMoney(p.priceYearEgp)).toBe(parseMoney(p.priceMonthEgp) * 10n);
  });
});
