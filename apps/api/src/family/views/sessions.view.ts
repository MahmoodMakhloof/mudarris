import type { AccessScope } from '../../common/access-scope';

export type AttendanceStatus = 'present' | 'absent' | 'late';
export type HomeworkStatus = 'not_submitted' | 'done' | 'not_done' | 'late';

export interface FamilyDaysView<S extends string> {
  month: string;
  today: string;
  counts: Partial<Record<S, number>>;
  /** Newest first; `notes` is present only in parent scope. */
  days: { date: string; groupId: string; status: S; notes?: string | null }[];
}

/** Attendance / homework rows for one tenant month. Teacher notes go to parent scope only; marked_by never leaves. */
export function familyDays<S extends string>(
  rows: { date: string; group_id: string; status: S; notes: string | null }[],
  scope: AccessScope,
  month: string,
  today: string,
): FamilyDaysView<S> {
  const sorted = [...rows].sort((a, b) => (a.date === b.date ? (a.group_id < b.group_id ? -1 : 1) : a.date < b.date ? 1 : -1));
  const counts: Partial<Record<S, number>> = {};
  for (const r of sorted) counts[r.status] = (counts[r.status] ?? 0) + 1;
  return {
    month,
    today,
    counts,
    days: sorted.map((r) => ({
      date: r.date,
      groupId: r.group_id,
      status: r.status,
      ...(scope === 'parent' ? { notes: r.notes } : {}),
    })),
  };
}
