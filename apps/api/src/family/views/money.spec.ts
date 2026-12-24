import { familyMoneyView, type MoneyEventRow, type MoneyInvoiceRow } from './money.parent';
import { AMOUNT_KEYS, subscriptionOf, type FamilySubscriptionView } from './money.student';

const MONEY_RE = /^-?\d{1,10}\.\d{2}$/;
const deepKeys = (o: unknown): string[] =>
  Array.isArray(o) ? o.flatMap(deepKeys) : o && typeof o === 'object' ? Object.entries(o).flatMap(([k, v]) => [k, ...deepKeys(v)]) : [];
const deepStrings = (o: unknown): string[] =>
  typeof o === 'string' ? [o] : Array.isArray(o) ? o.flatMap(deepStrings) : o && typeof o === 'object' ? Object.values(o).flatMap(deepStrings) : [];

describe('subscriptionOf (student scope)', () => {
  const cur = '2026-12';
  it.each<[string, { month: string; status: 'pending' | 'partial' | 'paid' | 'cancelled' | 'overdue' }[], FamilySubscriptionView]>([
    ['no invoices → none', [], { state: 'none', month: null }],
    ['only cancelled → none', [{ month: '2026-12', status: 'cancelled' }], { state: 'none', month: null }],
    ['current paid → paid (current)', [{ month: '2026-12', status: 'paid' }], { state: 'paid', month: '2026-12' }],
    ['latest paid when no current invoice', [{ month: '2026-10', status: 'paid' }, { month: '2026-11', status: 'paid' }], { state: 'paid', month: '2026-11' }],
    ['current pending → due', [{ month: '2026-11', status: 'paid' }, { month: '2026-12', status: 'pending' }], { state: 'due', month: '2026-12' }],
    ['current partial → due', [{ month: '2026-12', status: 'partial' }], { state: 'due', month: '2026-12' }],
    ['past month still in grace → due', [{ month: '2026-11', status: 'pending' }], { state: 'due', month: '2026-11' }],
    [
      'overdue beats due; earliest overdue month',
      [{ month: '2026-12', status: 'pending' }, { month: '2026-11', status: 'overdue' }, { month: '2026-10', status: 'overdue' }],
      { state: 'overdue', month: '2026-10' },
    ],
    ['future unpaid ignored (prepay window)', [{ month: '2026-12', status: 'paid' }, { month: '2027-01', status: 'pending' }], { state: 'paid', month: '2026-12' }],
    ['R2: only a future unpaid invoice → none (not paid)', [{ month: '2027-01', status: 'pending' }], { state: 'none', month: null }],
    ['R2: only future unpaid + cancelled → none', [{ month: '2027-01', status: 'partial' }, { month: '2026-11', status: 'cancelled' }], { state: 'none', month: null }],
    ['future partial ignored', [{ month: '2026-11', status: 'paid' }, { month: '2027-02', status: 'partial' }], { state: 'paid', month: '2026-11' }],
    ['cancelled current ignored', [{ month: '2026-11', status: 'paid' }, { month: '2026-12', status: 'cancelled' }], { state: 'paid', month: '2026-11' }],
    ['cancelled overdue-looking month ignored', [{ month: '2026-12', status: 'paid' }, { month: '2026-10', status: 'cancelled' }], { state: 'paid', month: '2026-12' }],
  ])('%s', (_name, invoices, expected) => {
    expect(subscriptionOf(invoices, cur)).toEqual(expected);
  });

  it('output carries no amount key and no money-shaped string', () => {
    for (const s of [subscriptionOf([{ month: '2026-12', status: 'pending' }], cur), subscriptionOf([], cur)]) {
      expect(deepKeys(s).filter((k) => (AMOUNT_KEYS as readonly string[]).includes(k))).toEqual([]);
      expect(deepStrings(s).filter((v) => MONEY_RE.test(v))).toEqual([]);
      expect(Object.keys(s).sort()).toEqual(['month', 'state']);
    }
  });
});

describe('familyMoneyView (parent scope)', () => {
  const inv = (o: Partial<MoneyInvoiceRow> & Pick<MoneyInvoiceRow, 'id' | 'month'>): MoneyInvoiceRow => ({
    status: 'pending',
    mode: 'monthly',
    session_count: null,
    gross: '250.00',
    discount: '0.00',
    adjustments_total: '0.00',
    net: '250.00',
    collected: '0.00',
    due_on: `${o.month}-28`,
    pay_by: `${o.month}-28`,
    cancel_reason: null,
    extras: [],
    ...o,
  });
  const ev = (o: Partial<MoneyEventRow> & Pick<MoneyEventRow, 'id' | 'ts'>): MoneyEventRow => ({
    kind: 'payment',
    month: '2026-11',
    amount: '10.00',
    method: 'cash',
    restores_event_id: null,
    counted: true,
    paid_on: o.ts.slice(0, 10),
    ...o,
  });
  const base = { today: '2026-12-10', currentMonth: '2026-12', graceDays: 5, creditBalance: null as string | null, classPrice: null as bigint | null, payTo: null };

  it('the classes his credit covers, for who pays by the class only', () => {
    const left = (creditBalance: string | null, classPrice: bigint | null) => familyMoneyView({ ...base, creditBalance, classPrice, invoices: [], events: [] }).classesLeft;
    expect(left('150.00', 5000n)).toBe(3);
    expect(left('149.99', 5000n)).toBe(2);
    expect(left(null, 5000n)).toBe(0);
    expect(left('-50.00', 5000n)).toBe(0);
    expect(left('150.00', null)).toBeNull();
  });

  it('paid is capped at net; excess not double-counted; cancelled invoice paid/remaining 0.00', () => {
    const v = familyMoneyView({
      ...base,
      creditBalance: '70.00', payTo: null,
      invoices: [
        inv({ id: 'a', month: '2026-10', status: 'paid', collected: '320.00', due_on: '2026-10-31', pay_by: '2026-11-05' }),
        inv({ id: 'c', month: '2026-09', status: 'cancelled', collected: '40.00', cancel_reason: 'holiday' }),
      ],
      events: [],
    });
    expect(v.creditBalance).toBe('70.00');
    expect(v.invoices.map((i) => i.id)).toEqual(['a', 'c']);
    expect(v.invoices[0]).toMatchObject({ status: 'paid', paid: '250.00', remaining: '0.00', payBy: '2026-11-05' });
    expect(v.invoices[1]).toMatchObject({ status: 'cancelled', paid: '0.00', remaining: '0.00', cancelReason: 'holiday' });
    expect(v.outstandingTotal).toBe('0.00');
  });

  it('displayStatus at today; outstanding sums current and past unpaid, never future or cancelled', () => {
    const v = familyMoneyView({
      ...base,
      invoices: [
        inv({ id: 'f', month: '2027-01', due_on: '2027-01-31', pay_by: '2027-02-05' }),
        inv({ id: 'd', month: '2026-12', status: 'partial', collected: '100.00', due_on: '2026-12-31', pay_by: '2027-01-05' }),
        inv({ id: 'n', month: '2026-11', due_on: '2026-11-30', pay_by: '2026-12-05' }),
        inv({ id: 'x', month: '2026-10', status: 'cancelled', due_on: '2026-10-31', pay_by: '2026-11-05' }),
      ],
      events: [],
    });
    expect(v.invoices.map((i) => [i.id, i.status, i.remaining])).toEqual([
      ['f', 'pending', '250.00'],
      ['d', 'partial', '150.00'],
      ['n', 'overdue', '250.00'],
      ['x', 'cancelled', '0.00'],
    ]);
    expect(v.outstandingTotal).toBe('400.00');
    expect(v.creditBalance).toBe('0.00');
    expect(v.today).toBe('2026-12-10');
  });

  it('payments: counted only; reopens/voided hidden; restore shown with the root original method and date; credit_applied; refund', () => {
    const v = familyMoneyView({
      ...base,
      invoices: [],
      events: [
        ev({ id: 'p0', ts: '2026-11-02T09:00:00.000000', amount: '30.00', counted: false }),
        ev({ id: 'r1', kind: 'reopen', ts: '2026-11-02T10:00:00.000000', amount: null, method: null, counted: false }),
        ev({ id: 'p1', ts: '2026-11-02T09:30:00.000000', amount: '100.00', counted: false, method: 'cash' }),
        ev({ id: 'p2', ts: '2026-11-02T12:00:00.000000', amount: '150.00', method: 'instapay' }),
        // restore of p1 was itself voided and restored again: the shown method/date are p1's.
        ev({ id: 's1', ts: '2026-11-05T08:00:00.000000', amount: '100.00', method: 'restore', restores_event_id: 'p1', counted: false }),
        ev({ id: 's2', ts: '2026-11-07T08:00:00.000000', amount: '100.00', method: 'restore', restores_event_id: 's1', paid_on: '2026-11-07' }),
        ev({ id: 'c1', kind: 'credit', ts: '2026-11-03T08:00:00.000000', amount: '20.00', method: null }),
        ev({ id: 'f1', kind: 'refund', month: null, ts: '2026-11-08T08:00:00.000000', amount: '5.00', method: null }),
      ],
    });
    expect(v.payments).toEqual([
      { id: 'f1', kind: 'refund', month: null, amount: '5.00', method: null, paidOn: '2026-11-08' },
      { id: 'c1', kind: 'credit_applied', month: '2026-11', amount: '20.00', method: null, paidOn: '2026-11-03' },
      { id: 'p2', kind: 'payment', month: '2026-11', amount: '150.00', method: 'instapay', paidOn: '2026-11-02' },
      { id: 's2', kind: 'payment', month: '2026-11', amount: '100.00', method: 'cash', paidOn: '2026-11-02' },
    ]);
  });

  it('ties on the same instant break by id', () => {
    const v = familyMoneyView({
      ...base,
      invoices: [],
      events: [ev({ id: 'b', ts: '2026-11-02T09:00:00.000000' }), ev({ id: 'a', ts: '2026-11-02T09:00:00.000000' })],
    });
    expect(v.payments.map((p) => p.id)).toEqual(['a', 'b']);
  });

  it('exposes no internal keys', () => {
    const v = familyMoneyView({
      ...base,
      invoices: [inv({ id: 'a', month: '2026-12' })],
      events: [ev({ id: 's', ts: '2026-11-02T09:00:00.000000', method: 'restore', restores_event_id: 'p' }), ev({ id: 'p', ts: '2026-11-01T09:00:00.000000', counted: false })],
    });
    const keys = deepKeys(v);
    for (const k of ['pricing', 'origin', 'overpaid', 'lastReopenTs', 'last_reopen_ts', 'seenEventIds', 'restoresEventId', 'restores_event_id', 'actorId', 'note', 'collected', 'counted', 'ts'])
      expect(keys).not.toContain(k);
    expect(deepStrings(v)).not.toContain('restore');
  });

  it('M6: a broken restore chain is fail-soft (own date, method other), not a throw', () => {
    const v = familyMoneyView({
      ...base,
      invoices: [inv({ id: 'a', month: '2026-12' })],
      events: [
        ev({ id: 'orphan', ts: '2026-11-05T08:00:00.000000', method: 'restore', restores_event_id: 'gone', paid_on: '2026-11-05' }),
        ev({ id: 'cyc1', ts: '2026-11-06T08:00:00.000000', method: 'restore', restores_event_id: 'cyc2', paid_on: '2026-11-06' }),
        ev({ id: 'cyc2', ts: '2026-11-07T08:00:00.000000', method: 'restore', restores_event_id: 'cyc1', paid_on: '2026-11-07' }),
      ],
    });
    expect(v.payments.map((p) => [p.id, p.method, p.paidOn])).toEqual([
      ['cyc2', 'other', '2026-11-07'],
      ['cyc1', 'other', '2026-11-06'],
      ['orphan', 'other', '2026-11-05'],
    ]);
  });
});
