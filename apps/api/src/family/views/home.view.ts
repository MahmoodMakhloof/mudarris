import type { FamilyExamResultSummary } from '../exams.source';
import type { FamilyClassChange } from './classes.view';
import type { FamilyDaysView } from './sessions.view';
import type { AttendanceStatus, HomeworkStatus } from './sessions.view';
import type { FamilyInvoiceView, FamilyPaymentView } from './money.parent';
import type { FamilySubscriptionView } from './money.student';
import type { FamilyStudentView } from './student.view';
import type { FamilyTeacherView } from './teacher.view';

export interface FamilyHomeBase {
  scope: 'parent' | 'student';
  /** Tenant today / current month. */
  today: string;
  month: string;
  teacher: FamilyTeacherView;
  student: FamilyStudentView;
  /** Current month: counts plus the last 5 days (newest first). No notes in either scope. */
  attendance: { counts: Partial<Record<AttendanceStatus, number>>; lastDays: { date: string; status: AttendanceStatus }[] };
  homework: { counts: Partial<Record<HomeworkStatus, number>>; lastDays: { date: string; status: HomeworkStatus }[] };
  latestExam: FamilyExamResultSummary | null;
  /** Changes of the group's classes from today on (by the timetable's day or the new one), by day. */
  classChanges: FamilyClassChange[];
  /** The last class with something written: what was taught, the homework. */
  lastClass: { date: string; topic: string | null; homework: string | null } | null;
}

export interface FamilyHomeParent extends FamilyHomeBase {
  scope: 'parent';
  money: { currentInvoice: FamilyInvoiceView | null; outstandingTotal: string; creditBalance: string; classesLeft: number | null; lastPayment: FamilyPaymentView | null };
}

export interface FamilyHomeStudent extends FamilyHomeBase {
  scope: 'student';
  /** No `money` key at all. */
  subscription: FamilySubscriptionView;
}

export type FamilyHomeView = FamilyHomeParent | FamilyHomeStudent;

/** Home slice of a month's days: counts and the last 5 days as {date, status}. */
export function homeDays<S extends string>(v: FamilyDaysView<S>): { counts: Partial<Record<S, number>>; lastDays: { date: string; status: S }[] } {
  return { counts: v.counts, lastDays: v.days.slice(0, 5).map((d) => ({ date: d.date, status: d.status })) };
}
