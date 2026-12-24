import type { ClassDay } from '../../sessions/class-days';

/** A class that is not held as the timetable says. */
export interface FamilyClassChange {
  /** The day the timetable has it, or the day of an extra class. */
  date: string;
  plan: 'cancelled' | 'moved' | 'extra';
  /** Of a moved class. */
  newDate: string | null;
  /** `HH:MM`, of a moved or an extra class. */
  newTime: string | null;
  durationMinutes: number | null;
  note: string | null;
}

export interface FamilyClassesView {
  month: string;
  today: string;
  /** Newest first. Only days with something to say. */
  days: { date: string; topic: string | null; homework: string | null; change: FamilyClassChange | null }[];
}

/** One change, or none for a row that only has a log. Who wrote it never leaves. */
export function familyClassChange(r: ClassDay): FamilyClassChange[] {
  return r.plan === null
    ? []
    : [{ date: r.date, plan: r.plan, newDate: r.newDate, newTime: r.newTime, durationMinutes: r.durationMinutes, note: r.note }];
}

export function familyClassesView(rows: ClassDay[], month: string, today: string): FamilyClassesView {
  return {
    month,
    today,
    days: [...rows]
      .sort((a, b) => (a.date < b.date ? 1 : -1))
      .map((r) => ({ date: r.date, topic: r.topic, homework: r.homework, change: familyClassChange(r)[0] ?? null })),
  };
}
