import { v5 } from 'uuid';

/** Fixed namespace; the Dart app (Phase 3) uses the same value to derive ids offline. */
export const MONEY_ID_NAMESPACE = '3c9a5e0f-8d27-4b6e-a1f4-52e07b9d6c13';

/** Deterministic invoice id: uuid v5 of `invoice|<studentId lowercase>|<YYYY-MM>`. */
export function invoiceId(studentId: string, month: string): string {
  return v5(`invoice|${studentId.toLowerCase()}|${month}`, MONEY_ID_NAMESPACE);
}

/** Deterministic billing calendar row id: uuid v5 of `billing_calendar|<YYYY-MM>`. */
export function calendarRowId(month: string): string {
  return v5(`billing_calendar|${month}`, MONEY_ID_NAMESPACE);
}

/**
 * Id of the restore event a money_conflict.resolve restore_payment appends for one voided
 * event (R13): uuid v5 of `<commandId lowercase>|<eventId lowercase>`. Deterministic, so a
 * replayed or retried command can never append a second restore of the same event.
 */
export function restoreEventId(commandId: string, eventId: string): string {
  return v5(`${commandId.toLowerCase()}|${eventId.toLowerCase()}`, MONEY_ID_NAMESPACE);
}
