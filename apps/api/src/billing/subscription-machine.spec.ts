import {
  addMonthsCairo, cairoDay, cairoDaysBetween, dueAction, onPaymentSuccess, onRenewalFailure,
  daysLeftUntil, trialEndsAtFor, GRACE_DAYS, RETRY_DAYS, SUSPEND_DAY, RENEWAL_REMINDER_DAYS, type SubState,
} from './subscription-machine';

const base: SubState = {
  status: 'active', planCode: 'pro', interval: 'month', trialEndsAt: null, currentPeriodEnd: null,
  pastDueSince: null, autoRenew: true, cancelAtPeriodEnd: false, creditMonths: 0, paymentMethod: 'card',
};
const D = (s: string) => new Date(s);

describe('constants', () => {
  it('pins the schedule', () => {
    expect([RENEWAL_REMINDER_DAYS, GRACE_DAYS, RETRY_DAYS, SUSPEND_DAY]).toEqual([3, 5, [3, 5], 6]);
  });
});

describe('Cairo day helpers', () => {
  it('23:30Z is already tomorrow in Cairo', () => {
    expect(cairoDay(D('2026-12-04T23:30:00Z'))).toBe('2026-12-05');
    expect(cairoDay(D('2026-12-04T21:59:00Z'))).toBe('2026-12-04');
  });
  it('cairoDaysBetween counts calendar days across the Egypt DST change (Fri 2026-04-24)', () => {
    expect(cairoDaysBetween(D('2026-04-23T10:00:00Z'), D('2026-04-26T10:00:00Z'))).toBe(3);
    expect(cairoDaysBetween(D('2026-04-23T21:30:00Z'), D('2026-04-26T09:00:00Z'))).toBe(3);
    expect(cairoDaysBetween(D('2026-10-28T10:00:00Z'), D('2026-10-31T10:00:00Z'))).toBe(3);
  });
  it('cairoDaysBetween is calendar based, not 24h based', () => {
    expect(cairoDaysBetween(D('2026-12-04T22:30:00Z'), D('2026-12-05T08:00:00Z'))).toBe(0);
    expect(cairoDaysBetween(D('2026-12-04T10:00:00Z'), D('2026-12-04T22:30:00Z'))).toBe(1);
  });
  it('addMonthsCairo clamps month end', () => {
    expect(cairoDay(addMonthsCairo(D('2027-01-31T10:00:00Z'), 1))).toBe('2027-02-28');
    expect(cairoDay(addMonthsCairo(D('2028-01-31T10:00:00Z'), 1))).toBe('2028-02-29');
    expect(cairoDay(addMonthsCairo(D('2026-12-15T10:00:00Z'), 12))).toBe('2027-12-15');
    expect(cairoDay(addMonthsCairo(D('2026-11-30T10:00:00Z'), 3))).toBe('2027-02-28');
  });
  it('addMonthsCairo keeps the Cairo time of day across DST', () => {
    // 10:00Z in winter = 12:00 Cairo; +6 months lands in summer time: 12:00 Cairo = 09:00Z
    expect(addMonthsCairo(D('2026-03-15T10:00:00Z'), 6).toISOString()).toBe('2026-09-15T09:00:00.000Z');
  });
});

describe('trial', () => {
  // RULE: trialEndsAt = the end of Cairo calendar day (cairoDay(createdAt) + trialDays), i.e. Cairo
  // midnight starting day +31. The creation day does not count as day 1 of the 30.
  const created = D('2026-12-04T23:30:00Z'); // Cairo day 2026-12-05
  const ends = trialEndsAtFor(created, 30);
  const trial: SubState = { ...base, status: 'trial', trialEndsAt: ends, currentPeriodEnd: null };
  it('ends at Cairo midnight starting 2027-01-05', () => {
    expect(ends.toISOString()).toBe('2027-01-04T22:00:00.000Z');
    expect(cairoDay(new Date(ends.getTime() - 60_000))).toBe('2027-01-04');
    expect(cairoDay(ends)).toBe('2027-01-05');
  });
  it('dueAction is none a minute before, expire_trial a minute after', () => {
    expect(dueAction(trial, new Date(ends.getTime() - 60_000))).toBe('none');
    expect(dueAction(trial, new Date(ends.getTime() + 60_000))).toBe('expire_trial');
  });
  it('5 days left is none', () => {
    expect(dueAction(trial, new Date(ends.getTime() - 5 * 86_400_000))).toBe('none');
  });
  it('summer time offset (+3) is respected', () => {
    expect(trialEndsAtFor(D('2026-06-01T10:00:00Z'), 30).toISOString()).toBe('2026-07-01T21:00:00.000Z');
  });
});

describe('daysLeftUntil', () => {
  it('a trial says its own length on the first day and 0 on the last', () => {
    const start = D('2026-12-24T03:33:00Z');
    const end = trialEndsAtFor(start, 30);
    expect(daysLeftUntil(start, end)).toBe(30);
    expect(daysLeftUntil(D('2027-01-23T20:00:00Z'), end)).toBe(0); // 22:00 in Cairo, the last evening
    expect(daysLeftUntil(D('2027-02-01T10:00:00Z'), end)).toBe(0);
  });
});

describe('dueAction active', () => {
  const end = D('2026-12-20T10:00:00Z');
  const s: SubState = { ...base, currentPeriodEnd: end };
  it('reminder exactly 3 Cairo days before', () => {
    expect(dueAction(s, D('2026-12-17T08:00:00Z'))).toBe('reminder');
    expect(dueAction(s, D('2026-12-16T08:00:00Z'))).toBe('none');
    expect(dueAction(s, D('2026-12-18T08:00:00Z'))).toBe('none');
  });
  it('charge on expiry day for auto-renew card', () => {
    expect(dueAction(s, D('2026-12-20T03:00:00Z'))).toBe('charge');
    expect(dueAction(s, D('2026-12-20T11:00:00Z'))).toBe('charge');
  });
  it('cancelAtPeriodEnd: none until expiry, cancel after', () => {
    const c = { ...s, cancelAtPeriodEnd: true };
    expect(dueAction(c, D('2026-12-17T08:00:00Z'))).toBe('none');
    expect(dueAction(c, D('2026-12-20T09:00:00Z'))).toBe('none');
    expect(dueAction(c, D('2026-12-20T10:00:01Z'))).toBe('cancel');
  });
});

describe('dueAction past_due timeline', () => {
  const since = D('2026-12-20T10:00:00Z');
  const s: SubState = { ...base, status: 'past_due', pastDueSince: since };
  const day = (n: number) => new Date(since.getTime() + n * 86_400_000);
  it.each([[0, 'none'], [1, 'none'], [2, 'none'], [3, 'retry'], [4, 'none'], [5, 'final_retry'], [6, 'suspend'], [9, 'suspend']])(
    'day %i -> %s', (n, a) => expect(dueAction(s, day(n))).toBe(a),
  );
  it('suspended and cancelled do nothing', () => {
    expect(dueAction({ ...s, status: 'suspended' }, day(20))).toBe('none');
    expect(dueAction({ ...s, status: 'cancelled' }, day(20))).toBe('none');
  });
});

describe('onPaymentSuccess extends from the paid end while active (final I3)', () => {
  const end = new Date('2027-01-20T10:00:00Z');
  const active = { status: 'active', planCode: 'basic', interval: 'month', trialEndsAt: null, currentPeriodEnd: end, pastDueSince: null, autoRenew: true, cancelAtPeriodEnd: false, creditMonths: 0, paymentMethod: 'card' } as const;
  it('early renewal keeps the remaining days', () => {
    const n = onPaymentSuccess({ ...active }, { planCode: 'basic', interval: 'month', paidAt: new Date('2027-01-01T10:00:00Z') });
    expect(n.currentPeriodEnd).toEqual(addMonthsCairo(end, 1));
  });
  it('past_due, suspended and an expired period restart at paidAt', () => {
    const paidAt = new Date('2027-01-25T10:00:00Z');
    for (const st of ['past_due', 'suspended'] as const) {
      expect(onPaymentSuccess({ ...active, status: st }, { planCode: 'basic', interval: 'month', paidAt }).currentPeriodEnd).toEqual(addMonthsCairo(paidAt, 1));
    }
    expect(onPaymentSuccess({ ...active }, { planCode: 'basic', interval: 'month', paidAt }).currentPeriodEnd).toEqual(addMonthsCairo(paidAt, 1));
  });
});

describe('onPaymentSuccess', () => {
  const paidAt = D('2026-12-04T10:00:00Z');
  it.each(['suspended', 'past_due', 'trial'] as const)('%s -> active, period from paidAt', (status) => {
    const n = onPaymentSuccess(
      { ...base, status, pastDueSince: D('2026-11-01T00:00:00Z'), trialEndsAt: D('2027-01-01T00:00:00Z') },
      { planCode: 'basic', interval: 'month', paidAt },
    );
    expect(n.status).toBe('active');
    expect(n.planCode).toBe('basic');
    expect(n.pastDueSince).toBeNull();
    expect(n.currentPeriodEnd).toEqual(addMonthsCairo(paidAt, 1));
  });
  it('annual is +12 months', () => {
    const n = onPaymentSuccess(base, { planCode: 'pro', interval: 'year', paidAt });
    expect(n.interval).toBe('year');
    expect(n.currentPeriodEnd).toEqual(addMonthsCairo(paidAt, 12));
  });
  it('credit months extend the period and are zeroed', () => {
    const n = onPaymentSuccess({ ...base, creditMonths: 2 }, { planCode: 'pro', interval: 'month', paidAt });
    expect(n.currentPeriodEnd).toEqual(addMonthsCairo(paidAt, 3));
    expect(n.creditMonths).toBe(0);
  });
  it('clears cancelAtPeriodEnd and records the payment method', () => {
    const n = onPaymentSuccess({ ...base, cancelAtPeriodEnd: true }, { planCode: 'pro', interval: 'month', paidAt, paymentMethod: 'wallet' });
    expect(n.cancelAtPeriodEnd).toBe(false);
    expect(n.paymentMethod).toBe('wallet');
  });
});

describe('onRenewalFailure', () => {
  it('goes past_due and keeps the first pastDueSince', () => {
    const a = onRenewalFailure(base, D('2026-12-20T10:00:00Z'));
    expect(a.status).toBe('past_due');
    const b = onRenewalFailure(a, D('2026-12-23T10:00:00Z'));
    expect(b.pastDueSince).toEqual(D('2026-12-20T10:00:00Z'));
  });
  it('leaves suspended / cancelled / trial untouched', () => {
    for (const status of ['suspended', 'cancelled', 'trial'] as const) {
      expect(onRenewalFailure({ ...base, status }, D('2026-12-20T10:00:00Z')).status).toBe(status);
    }
  });
});
