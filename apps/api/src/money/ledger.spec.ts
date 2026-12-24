import {
  collectedByTwo,
  creditUndoneByHand,
  deriveInvoiceState,
  displayStatus,
  LedgerEvent,
  reopenEffectiveTs,
  unseenVoidedEvents,
  voidedBy,
  voidedPaymentConflict,
  withDerivedReopenTs,
} from './ledger';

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

describe('voidedPaymentConflict (R13: per-event voided_payment)', () => {
  const ro = (id: string, ts: string, seen: string[]): LedgerEvent => ({ id, kind: 'reopen', amount: null, effectiveTs: at(ts), seenEventIds: seen });
  const restore = (id: string, of: string, amount: bigint, ts: string): LedgerEvent => ({ ...pay(id, amount, ts), restoresEventId: of });
  const none = new Set<string>();
  const P0 = pay('p0', 10000n, '2026-11-01T09:00:00Z');
  const P1 = pay('p1', 20000n, '2026-11-01T12:00:00Z');
  const R = ro('r', '2026-11-01T10:00:00Z', ['p0']);
  const P2 = pay('p2', 5000n, '2026-11-01T09:30:00Z');

  it('Review Focus 2: R saw P0 but also voids the late P2 → {p2} 50.00, identical for all 24 arrival orders', () => {
    for (const order of permutations([P0, P1, R, P2])) expect(voidedPaymentConflict(order, none)).toEqual({ amount: 5000n, eventIds: ['p2'] });
    expect(voidedPaymentConflict([P0, P1, R], none)).toEqual({ amount: 0n, eventIds: [] });
  });

  it('no reopen → nothing; a reopen that saw nothing flags every older payment', () => {
    expect(voidedPaymentConflict([P0, P1], none)).toEqual({ amount: 0n, eventIds: [] });
    expect(voidedPaymentConflict([P0, P2, ro('r0', '2026-11-01T10:00:00Z', [])], none)).toEqual({ amount: 15000n, eventIds: ['p0', 'p2'] });
  });

  it('(3) mixed cash + credit: the reopen saw the cash, the credit is never a conflict → nothing (old window formula: 100.00)', () => {
    const mixed = [pay('p', 10000n, '2026-11-01T08:00:00Z'), credit('c', 15000n, '2026-11-01T08:30:00Z'), ro('r', '2026-11-01T09:00:00Z', ['p'])];
    for (const order of permutations(mixed)) expect(voidedPaymentConflict(order, none)).toEqual({ amount: 0n, eventIds: [] });
    // Nothing seen: only the cash, never the credit.
    expect(voidedPaymentConflict([mixed[0], mixed[1], ro('r', '2026-11-01T09:00:00Z', [])], none)).toEqual({ amount: 10000n, eventIds: ['p'] });
  });

  it('(4) an older reopen B (seen []) and a newer A (seen [P1]) → P1 was knowingly voided: nothing, in every order', () => {
    const events = [pay('P1', 10000n, '2026-11-01T09:00:00Z'), ro('B', '2026-11-01T10:00:00Z', []), ro('A', '2026-11-01T11:00:00Z', ['P1'])];
    for (const order of permutations(events)) expect(voidedPaymentConflict(order, none)).toEqual({ amount: 0n, eventIds: [] });
  });

  it('R15: a reopen listing an event later than its stored time moves past it, so the event is voided AND seen', () => {
    const late = pay('late', 7000n, '2026-11-01T10:30:00Z');
    const events = [late, ro('r1', '2026-11-01T10:00:00Z', ['late']), ro('r2', '2026-11-01T11:00:00Z', [])];
    for (const order of permutations(events)) expect(voidedPaymentConflict(order, none)).toEqual({ amount: 0n, eventIds: [] });
    // Not listed by any reopen: flagged.
    expect(voidedPaymentConflict([late, ro('r2', '2026-11-01T11:00:00Z', [])], none)).toEqual({ amount: 7000n, eventIds: ['late'] });
  });

  it('(5) acknowledged events stay out; a later voided event opens with only itself', () => {
    const R0 = ro('r', '2026-11-01T10:00:00Z', []);
    expect(voidedPaymentConflict([P0, R0], new Set(['p0']))).toEqual({ amount: 0n, eventIds: [] });
    for (const order of permutations([P0, R0, P2])) expect(voidedPaymentConflict(order, new Set(['p0']))).toEqual({ amount: 5000n, eventIds: ['p2'] });
  });

  it('restored events stay out exactly by id; a later unseen reopen of a restore flags the restore event itself', () => {
    const base = [P0, P1, R, P2];
    const s1 = restore('s1', 'p2', 5000n, '2026-11-02T00:00:00Z');
    expect(voidedPaymentConflict([...base, s1], none)).toEqual({ amount: 0n, eventIds: [] });
    const P3 = pay('p3', 2000n, '2026-11-01T09:45:00Z');
    for (const order of permutations([P0, R, P2, s1, P3])) expect(voidedPaymentConflict(order, none)).toEqual({ amount: 2000n, eventIds: ['p3'] });
    // A reopen after the restore that saw P1 and the restore: nothing counted twice.
    expect(voidedPaymentConflict([...base, s1, ro('r2', '2026-11-03T00:00:00Z', ['p1', 's1'])], none)).toEqual({ amount: 0n, eventIds: [] });
    // The same reopen having seen only P1 (voided, but seen): the restore itself is voided unseen (once, by its own id).
    expect(voidedPaymentConflict([...base, s1, ro('r2', '2026-11-03T00:00:00Z', ['p1'])], none)).toEqual({ amount: 5000n, eventIds: ['s1'] });
  });

  it('a reopen without seenEventIds is a corrupt ledger', () => {
    expect(() => unseenVoidedEvents([P0, reopen('r', '2026-11-01T10:00:00Z')])).toThrow(/seenEventIds/);
  });
});

describe('money in advance (V-ADVANCE)', () => {
  const by = (id: string, actorId: string, extra: Partial<LedgerEvent> = {}): LedgerEvent => ({ ...pay(id, 100n, '2026-11-01T10:00:00Z'), actorId, ...extra });

  it('only two people make a month that may have been collected twice', () => {
    expect(collectedByTwo([by('a', 'sami'), by('b', 'sami')], ['a', 'b'])).toBe(false);
    expect(collectedByTwo([by('a', 'sami'), by('b', 'mona')], ['a', 'b'])).toBe(true);
    // One that no longer counts, and credit, are nobody's collecting.
    expect(collectedByTwo([by('a', 'sami'), by('b', 'mona')], ['a'])).toBe(false);
    expect(collectedByTwo([by('a', 'sami'), { ...credit('c', 100n, '2026-11-01T10:00:00Z'), actorId: 'mona' }], ['a', 'c'])).toBe(false);
    // Put back by Mona, taken by Sami: Sami's.
    expect(collectedByTwo([by('a', 'sami'), by('b', 'sami'), by('r', 'mona', { restoresEventId: 'b' })], ['a', 'r'])).toBe(false);
  });

  it('credit is off by hand once a reopen showed credit and no payment', () => {
    const undo = (seen: string[]): LedgerEvent => ({ ...reopen('r', '2026-11-02T10:00:00Z'), seenEventIds: seen });
    const events = [by('p', 'sami'), credit('c', 100n, '2026-11-01T10:00:00Z')];
    expect(creditUndoneByHand([...events, undo(['c'])])).toBe(true);
    expect(creditUndoneByHand([...events, undo(['p', 'c'])])).toBe(false);
    expect(creditUndoneByHand([...events, undo(['p'])])).toBe(false);
    expect(creditUndoneByHand([...events, undo([])])).toBe(false);
    expect(creditUndoneByHand(events)).toBe(false);
  });
});

describe('reopenEffectiveTs (R13)', () => {
  it('raises the clamped client time to 1 ms after the newest seen event; never lowers it', () => {
    const seen = [pay('a', 1n, '2026-11-01T10:00:00.000Z'), pay('b', 1n, '2026-11-01T10:05:00.123Z')];
    expect(reopenEffectiveTs(at('2026-11-01T08:00:00Z'), seen)).toEqual(at('2026-11-01T10:05:00.124Z'));
    expect(reopenEffectiveTs(at('2026-11-01T11:00:00Z'), seen)).toEqual(at('2026-11-01T11:00:00Z'));
    expect(reopenEffectiveTs(at('2026-11-01T11:00:00Z'), [])).toEqual(at('2026-11-01T11:00:00Z'));
  });
});

describe('withDerivedReopenTs (R15: reopen time derived from the set)', () => {
  const ro = (id: string, ts: string, seen: string[]): LedgerEvent => ({ id, kind: 'reopen', amount: null, effectiveTs: at(ts), seenEventIds: seen });
  it('a seen event later than the stored reopen time moves the reopen past it, in every arrival order', () => {
    const P = pay('p', 10000n, '2026-11-01T11:00:00Z');
    const R = ro('r', '2026-11-01T10:00:00Z', ['p']);
    expect(withDerivedReopenTs([P, R]).find((e) => e.id === 'r')!.effectiveTs).toEqual(at('2026-11-01T11:00:00.001Z'));
    for (const order of permutations([P, R, pay('q', 5000n, '2026-11-01T12:00:00Z')])) {
      expect(deriveInvoiceState(30000n, false, order)).toEqual({
        collected: 5000n,
        overpaid: 0n,
        status: 'partial',
        lastReopenTs: at('2026-11-01T11:00:00.001Z'),
        countedIds: ['q'],
      });
      expect(voidedPaymentConflict(order, new Set())).toEqual({ amount: 0n, eventIds: [] });
    }
  });
  it('unknown seen ids and reopen ids are ignored; the stored time is never lowered', () => {
    const R = ro('r', '2026-11-01T10:00:00Z', ['nope', 'r0']);
    const R0 = ro('r0', '2026-11-01T12:00:00Z', []);
    expect(withDerivedReopenTs([R, R0, pay('p', 1n, '2026-11-01T09:00:00Z')]).map((e) => e.effectiveTs)).toEqual([
      at('2026-11-01T10:00:00Z'),
      at('2026-11-01T12:00:00Z'),
      at('2026-11-01T09:00:00Z'),
    ]);
  });
});
