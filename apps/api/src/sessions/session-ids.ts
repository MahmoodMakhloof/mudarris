import { v5 } from 'uuid';

/** Fixed namespace; the Dart app (Phase 3) uses the same value to derive ids offline. */
export const SESSION_ID_NAMESPACE = '6f1d7c1e-2a9b-4c55-9a51-3f0d6f2b8e10';

/** Deterministic row id of a class's log: uuid v5 of `class|groupId|date`. */
export function classDayId(groupId: string, date: string): string {
  return v5(`class|${groupId.toLowerCase()}|${date}`, SESSION_ID_NAMESPACE);
}

/** Deterministic row id of an attendance/homework mark: uuid v5 of `kind|studentId|groupId|date`. */
export function sessionRowId(kind: 'attendance' | 'homework', studentId: string, groupId: string, date: string): string {
  return v5(`${kind}|${studentId.toLowerCase()}|${groupId.toLowerCase()}|${date}`, SESSION_ID_NAMESPACE);
}
