import type { AccessScope } from '../../common/access-scope';
import type { ClassLog } from '../../sessions/class-days';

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

type Day<S extends string> = FamilyDaysView<S>['days'][number];

export interface FamilyAttendanceView extends Omit<FamilyDaysView<AttendanceStatus>, 'days'> {
  /** With what the class was about: whoever was away reads what he missed. */
  days: (Day<AttendanceStatus> & { topic: string | null; homework: string | null })[];
}

export function familyAttendanceView(view: FamilyDaysView<AttendanceStatus>, logs: ClassLog[]): FamilyAttendanceView {
  return {
    ...view,
    days: view.days.map((d) => {
      const log = logs.find((l) => l.groupId === d.groupId && l.held === d.date);
      return { ...d, topic: log?.topic ?? null, homework: log?.homework ?? null };
    }),
  };
}

export interface FamilyHomeworkView extends Omit<FamilyDaysView<HomeworkStatus>, 'days'> {
  /** What is asked for the next class, while nobody has marked it yet; null on other months. */
  due: { date: string; homework: string } | null;
  /** With the homework a mark is about: what the class before it asked for. */
  days: (Day<HomeworkStatus> & { homework: string | null })[];
}

/** How long a homework nobody marked still counts as asked. */
export const HOMEWORK_DUE_DAYS = 14;

/** `logs` by day, from before the month on. `groupId` is the student's group now, `since` the oldest day a homework may still be due from. */
export function familyHomeworkView(view: FamilyDaysView<HomeworkStatus>, logs: ClassLog[], now: { groupId: string | null; since: string }): FamilyHomeworkView {
  const asked = logs.filter((l): l is ClassLog & { homework: string } => l.homework !== null);
  const last = view.month === view.today.slice(0, 7) ? asked.filter((l) => l.groupId === now.groupId && l.held <= view.today && l.held >= now.since).at(-1) : undefined;
  const marked = last !== undefined && view.days.some((d) => d.date > last.held);
  return {
    ...view,
    due: last && !marked ? { date: last.held, homework: last.homework } : null,
    days: view.days.map((d) => ({ ...d, homework: asked.filter((l) => l.groupId === d.groupId && l.held < d.date).at(-1)?.homework ?? null })),
  };
}
