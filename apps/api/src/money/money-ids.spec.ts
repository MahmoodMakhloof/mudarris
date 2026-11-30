import { v5 } from 'uuid';
import { calendarRowId, invoiceId, MONEY_ID_NAMESPACE, restoreEventId } from './money-ids';

const S = '0b0e7d52-3c1a-4e8f-9d11-aa22bb33cc44';
const V5 = /^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

describe('money ids', () => {
  it('namespace is the shared constant', () => expect(MONEY_ID_NAMESPACE).toBe('3c9a5e0f-8d27-4b6e-a1f4-52e07b9d6c13'));
  it('invoiceId is a stable v5, case-insensitive in the student id, and month-sensitive', () => {
    const a = invoiceId(S, '2026-11');
    expect(a).toMatch(V5);
    expect(invoiceId(S, '2026-11')).toBe(a);
    expect(invoiceId(S.toUpperCase(), '2026-11')).toBe(a);
    expect(invoiceId(S, '2026-12')).not.toBe(a);
  });
  it('calendarRowId is a stable v5 distinct per month and from invoice ids', () => {
    expect(calendarRowId('2026-11')).toMatch(V5);
    expect(calendarRowId('2026-11')).toBe(calendarRowId('2026-11'));
    expect(calendarRowId('2026-11')).not.toBe(calendarRowId('2026-12'));
    expect(calendarRowId('2026-11')).not.toBe(invoiceId(S, '2026-11'));
  });
  it('restoreEventId = v5(`<commandId>|<eventId>`), lowercased, distinct per event', () => {
    const C = '9f8e7d6c-5b4a-4321-8fed-cba987654321';
    expect(restoreEventId(C, S)).toBe(v5(`${C}|${S}`, MONEY_ID_NAMESPACE));
    expect(restoreEventId(C.toUpperCase(), S.toUpperCase())).toBe(restoreEventId(C, S));
    expect(restoreEventId(C, S)).toMatch(V5);
    expect(restoreEventId(C, S)).not.toBe(restoreEventId(S, C));
  });
});
