import { deriveInvoiceState, displayStatus, LedgerEvent, unseenVoided, voidedBy } from './ledger';

const at = (iso: string): Date => new Date(iso);
const pay = (id: string, amount: bigint, ts: string): LedgerEvent => ({ id, kind: 'payment', amount, effectiveTs: at(ts) });
const credit = (id: string, amount: bigint, ts: string): LedgerEvent => ({ id, kind: 'credit', amount, effectiveTs: at(ts) });
const reopen = (id: string, ts: string): LedgerEvent => ({ id, kind: 'reopen', amount: null, effectiveTs: at(ts) });

function permutations<T>(xs: T[]): T[][] {
  if (xs.length <= 1) return [xs.slice()];
  return xs.flatMap((x, i) => permutations([...xs.slice(0, i), ...xs.slice(i + 1)]).map((rest) => [x, ...rest]));
}

describe('deriveInvoiceState', () => {
  it('two offline payments of 250.00 on a 250.00 invoice → collected 500.00, overpaid 250.00, paid', () => {
    const s = deriveInvoiceState(25000n, false, [pay('a', 25000n, '2026-11-25T09:00:00Z'), pay('b', 25000n, '2026-11-25T09:05:00Z')]);
    expect(s).toEqual({ collected: 50000n, overpaid: 25000n, status: 'paid', lastReopenTs: null, countedIds: ['a', 'b'] });
  });

  describe('Review Focus 2: late reopen after newer payments', () => {
    const P0 = pay('p0', 10000n, '2026-11-01T09:00:00Z');
    const P1 = pay('p1', 20000n, '2026-11-01T12:00:00Z');
    const R = reopen('r', '2026-11-01T10:00:00Z');
    const P2 = pay('p2', 5000n, '2026-11-01T09:30:00Z');

    it('before the reopen arrives: P0 + P1 → paid', () => {
      expect(deriveInvoiceState(30000n, false, [P0, P1])).toMatchObject({ collected: 30000n, status: 'paid' });
    });

    it('reopen at 10:00 voids P0 and the late P2; P1 still counts → 200.00 partial', () => {
      expect(deriveInvoiceState(30000n, false, [P0, P1, R, P2])).toEqual({
        collected: 20000n,
        overpaid: 0n,
        status: 'partial',
        lastReopenTs: at('2026-11-01T10:00:00Z'),
        countedIds: ['p1'],
      });
    });

    it('all 24 arrival orders give the identical derived state', () => {
      const perms = permutations([P0, P1, R, P2]);
      expect(perms).toHaveLength(24);
      const expected = deriveInvoiceState(30000n, false, [P0, P1, R, P2]);
      for (const order of perms) expect(deriveInvoiceState(30000n, false, order)).toEqual(expected);
      expect(expected).toMatchObject({ collected: 20000n, status: 'partial', countedIds: ['p1'] });
    });

    it('P2 arriving after the reopen is voided by it (voided_payment conflict amount 50.00)', () => {
      expect(voidedBy(R.effectiveTs, [P2], null)).toBe(5000n);
    });
  });

  it('a payment at exactly the reopen ts counts (>=)', () => {
    const s = deriveInvoiceState(30000n, false, [reopen('r', '2026-11-01T10:00:00Z'), pay('p', 10000n, '2026-11-01T10:00:00Z')]);
    expect(s).toMatchObject({ collected: 10000n, status: 'partial', countedIds: ['p'] });
  });

  it('two reopens: only the later one matters', () => {
    const events = [
      pay('p0', 10000n, '2026-11-01T08:00:00Z'),
      reopen('r1', '2026-11-01T09:00:00Z'),
      pay('p1', 10000n, '2026-11-01T10:00:00Z'),
      reopen('r2', '2026-11-01T11:00:00Z'),
      pay('p2', 7000n, '2026-11-01T12:00:00Z'),
    ];
    for (const order of [events, [...events].reverse()]) {
      expect(deriveInvoiceState(30000n, false, order)).toEqual({
        collected: 7000n,
        overpaid: 0n,
        status: 'partial',
        lastReopenTs: at('2026-11-01T11:00:00Z'),
        countedIds: ['p2'],
      });
    }
  });

  it('credits count like payments and are voided like payments', () => {
    const events = [credit('c0', 5000n, '2026-11-01T08:00:00Z'), reopen('r', '2026-11-01T09:00:00Z'), credit('c1', 30000n, '2026-11-01T10:00:00Z')];
    expect(deriveInvoiceState(30000n, false, events)).toMatchObject({ collected: 30000n, overpaid: 0n, status: 'paid', countedIds: ['c1'] });
  });

  it('cancelled with 100.00 collected → overpaid 100.00, cancelled', () => {
    const s = deriveInvoiceState(25000n, true, [pay('p', 10000n, '2026-11-01T09:00:00Z')]);
    expect(s).toEqual({ collected: 10000n, overpaid: 10000n, status: 'cancelled', lastReopenTs: null, countedIds: ['p'] });
  });

  it('cancelled with nothing collected → cancelled, overpaid 0', () => {
    expect(deriveInvoiceState(25000n, true, [])).toMatchObject({ collected: 0n, overpaid: 0n, status: 'cancelled' });
  });

  it('net 0 with no events → paid (nothing owed)', () => {
    expect(deriveInvoiceState(0n, false, [])).toEqual({ collected: 0n, overpaid: 0n, status: 'paid', lastReopenTs: null, countedIds: [] });
  });

  it('no events → pending', () => {
    expect(deriveInvoiceState(25000n, false, [])).toMatchObject({ collected: 0n, status: 'pending' });
  });

  it('countedIds are sorted regardless of input order', () => {
    const s = deriveInvoiceState(90000n, false, [pay('c', 1n, '2026-11-01T09:00:00Z'), pay('a', 1n, '2026-11-01T07:00:00Z'), pay('b', 1n, '2026-11-01T08:00:00Z')]);
    expect(s.countedIds).toEqual(['a', 'b', 'c']);
  });

  it('a payment or credit event without an amount is a corrupt ledger → throws', () => {
    expect(() => deriveInvoiceState(100n, false, [{ id: 'x', kind: 'payment', amount: null, effectiveTs: at('2026-11-01T09:00:00Z') }])).toThrow();
  });

  it('an event with an invalid (NaN) effectiveTs is a corrupt ledger → throws', () => {
    expect(() => deriveInvoiceState(100n, false, [pay('p', 100n, '2026-11-01T09:00:00Z'), reopen('r', 'not-a-date')])).toThrow(/r/);
    expect(() => deriveInvoiceState(100n, false, [pay('p', 100n, 'garbage')])).toThrow();
    expect(() => voidedBy(at('nope'), [pay('p', 100n, '2026-11-01T09:00:00Z')], null)).toThrow();
  });
});

describe('voidedBy', () => {
  const R = at('2026-11-01T10:00:00Z');
  it('voidedBy(R, [P0], null) === 100.00', () => {
    expect(voidedBy(R, [pay('p0', 10000n, '2026-11-01T09:00:00Z')], null)).toBe(10000n);
  });
  it('events at or after R are not voided', () => {
    expect(voidedBy(R, [pay('a', 10000n, '2026-11-01T10:00:00Z'), pay('b', 10000n, '2026-11-01T11:00:00Z')], null)).toBe(0n);
  });
  it('events before the prior reopen were already voided and are not counted again', () => {
    const events = [
      pay('old', 10000n, '2026-11-01T07:00:00Z'),
      reopen('r0', '2026-11-01T08:00:00Z'),
      pay('mid', 4000n, '2026-11-01T08:00:00Z'),
      credit('mid2', 1000n, '2026-11-01T09:00:00Z'),
    ];
    expect(voidedBy(R, events, at('2026-11-01T08:00:00Z'))).toBe(5000n);
  });
  it('ignores reopen events', () => {
    expect(voidedBy(R, [reopen('r0', '2026-11-01T08:00:00Z')], null)).toBe(0n);
  });
});

describe('displayStatus', () => {
  it('throws on a malformed dueOn or today instead of silently never-overdue', () => {
    expect(() => displayStatus('pending', '2026-11-3', 5, '2026-12-06')).toThrow();
    expect(() => displayStatus('pending', '2026-11-30', 5, '06/12/2026')).toThrow();
    expect(() => displayStatus('pending', '2026-02-30', 5, '2026-12-06')).toThrow();
    expect(() => displayStatus('paid', 'garbage', 5, '2026-12-06')).toThrow();
  });
  it('pending on the last grace day → pending', () => expect(displayStatus('pending', '2026-11-30', 5, '2026-12-05')).toBe('pending'));
  it('pending the day after grace → overdue', () => expect(displayStatus('pending', '2026-11-30', 5, '2026-12-06')).toBe('overdue'));
  it('partial the day after grace → overdue', () => expect(displayStatus('partial', '2026-11-30', 5, '2026-12-06')).toBe('overdue'));
  it('paid is never overdue', () => expect(displayStatus('paid', '2026-11-30', 5, '2026-12-06')).toBe('paid'));
  it('cancelled is never overdue', () => expect(displayStatus('cancelled', '2026-11-30', 5, '2027-01-01')).toBe('cancelled'));
  it('grace 0: overdue the day after dueOn', () => {
    expect(displayStatus('pending', '2026-02-28', 0, '2026-02-28')).toBe('pending');
    expect(displayStatus('pending', '2026-02-28', 0, '2026-03-01')).toBe('overdue');
  });
  it('grace crosses a year and a leap day', () => {
    expect(displayStatus('pending', '2028-02-28', 1, '2028-02-29')).toBe('pending');
    expect(displayStatus('pending', '2028-02-28', 1, '2028-03-01')).toBe('overdue');
    expect(displayStatus('pending', '2026-12-31', 3, '2027-01-03')).toBe('pending');
    expect(displayStatus('pending', '2026-12-31', 3, '2027-01-04')).toBe('overdue');
  });
});

describe('unseenVoided (voided_payment conflict amount)', () => {
  const seenReopen = (id: string, ts: string, seen: bigint): LedgerEvent => ({ id, kind: 'reopen', amount: null, effectiveTs: at(ts), seenCollected: seen });
  const P0 = pay('p0', 10000n, '2026-11-01T09:00:00Z');
  const P1 = pay('p1', 20000n, '2026-11-01T12:00:00Z');
  const R = seenReopen('r', '2026-11-01T10:00:00Z', 10000n);
  const P2 = pay('p2', 5000n, '2026-11-01T09:30:00Z');

  it('Review Focus 2: R saw P0 (100.00) but also voids the late P2 → 50.00, identical for all 24 arrival orders', () => {
    for (const order of permutations([P0, P1, R, P2])) expect(unseenVoided(order)).toBe(5000n);
    expect(unseenVoided([P0, P1, R])).toBe(0n);
  });

  it('no reopen → 0; a reopen that saw nothing voids everything older', () => {
    expect(unseenVoided([P0, P1])).toBe(0n);
    expect(unseenVoided([P0, seenReopen('r0', '2026-11-01T10:00:00Z', 0n)])).toBe(10000n);
  });

  it('two reopens: each covers its own window [previous reopen, reopen)', () => {
    const events = [
      P0, // window of r1
      seenReopen('r1', '2026-11-01T10:00:00Z', 10000n),
      pay('p3', 7000n, '2026-11-01T10:30:00Z'), // window of r2, seen
      pay('p4', 3000n, '2026-11-01T10:45:00Z'), // window of r2, unseen
      seenReopen('r2', '2026-11-01T11:00:00Z', 7000n),
    ];
    for (const order of permutations(events)) expect(unseenVoided(order)).toBe(3000n);
  });

  it('R12: a voided credit is never lost cash (it returns to the balance); unseen voiding is charged to cash first, capped at the cash', () => {
    const c = (id: string, amount: bigint, ts: string): LedgerEvent => ({ id, kind: 'credit', amount, effectiveTs: at(ts) });
    expect(unseenVoided([c('c', 25000n, '2026-11-01T09:00:00Z'), seenReopen('r', '2026-11-01T10:00:00Z', 0n)])).toBe(0n);
    // 100.00 cash + 150.00 credit voided, nothing seen → only the cash is missing.
    const mixed = [pay('p', 10000n, '2026-11-01T08:00:00Z'), c('c', 15000n, '2026-11-01T09:00:00Z'), seenReopen('r', '2026-11-01T10:00:00Z', 0n)];
    for (const order of permutations(mixed)) expect(unseenVoided(order)).toBe(10000n);
    // Saw 200.00 of the 250.00: 50.00 unseen, charged to cash.
    expect(unseenVoided([mixed[0], mixed[1], seenReopen('r', '2026-11-01T10:00:00Z', 20000n)])).toBe(5000n);
  });

  it('R12: restore events offset unseen cash once; growth leaves only the growth; a later reopen voiding a restore counts only if unseen', () => {
    const restore = (id: string, amount: bigint, ts: string): LedgerEvent => ({ ...pay(id, amount, ts), restore: true });
    const base = [P0, P1, R, P2]; // unseen 50.00
    const s1 = restore('s1', 5000n, '2026-11-02T00:00:00Z');
    expect(unseenVoided([...base, s1])).toBe(0n);
    const P3 = pay('p3', 2000n, '2026-11-01T09:45:00Z'); // late, in R's window
    for (const order of permutations([P0, R, P2, s1, P3])) expect(unseenVoided(order)).toBe(2000n);
    const s2 = restore('s2', 2000n, '2026-11-02T01:00:00Z');
    expect(unseenVoided([...base, P3, s1, s2])).toBe(0n);
    // A reopen after both restores that saw everything (P1 200.00 + 70.00 restored): no double count.
    expect(unseenVoided([...base, P3, s1, s2, seenReopen('r2', '2026-11-03T00:00:00Z', 27000n)])).toBe(0n);
    // The same reopen having seen only P1: the 70.00 restored cash is voided unseen again.
    expect(unseenVoided([...base, P3, s1, s2, seenReopen('r2', '2026-11-03T00:00:00Z', 20000n)])).toBe(7000n);
  });

  it('a reopen without seenCollected is a corrupt ledger', () => {
    expect(() => unseenVoided([reopen('r', '2026-11-01T10:00:00Z')])).toThrow(/seenCollected/);
  });
});
