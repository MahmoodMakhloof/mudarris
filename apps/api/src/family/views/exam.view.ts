import type { FamilyExamDetail, FamilyExamResultSummary } from '../exams.source';

/** A family-visible result joined with its exam (ExamFamilyReads; marks and percentage as decimal strings). */
export interface FamilyExamRow {
  examId: string;
  title: string;
  subject: string;
  examDate: string;
  status: string | null;
  essayState: string;
  effectiveScore: string;
  totalMarks: string;
  percentage: string;
  /** submittedAt, or the first-visible time for a paper entry (set whenever a row is visible; null only defensively). */
  shownAt: Date | null;
}

export interface FamilyAnswerRow {
  questionId: string;
  /** From 1, as on the student's own paper (each student may get their own order). */
  number: number;
  kind: 'mcq' | 'numeric' | 'essay';
  /** False for a question left blank. */
  answered: boolean;
  correct: boolean | null;
  marks: string | null;
  maxMarks: string | null;
  /** What the teacher wrote to the student about an essay. */
  note: string | null;
}

/**
 * `"85.50"` → 85.5 (display only; percentages are 0.00..100.00 with 2 decimals, exact as a double to
 * 2 places). Lives in the family view layer: exam arithmetic stays bigint in src/exams/marks.ts.
 */
export function familyPercent(p: string): number {
  if (!/^\d{1,3}\.\d{2}$/.test(p)) throw new Error(`Malformed percentage: ${p.slice(0, 20)}`);
  return Number(p);
}

/**
 * The family shape of a result (T7-m4): never ResultView, so staff internals (approvedBy, tabSwitches,
 * submission ids, raw answers) cannot leak. `score` is the effective score (score + bonus, capped), the
 * same figure `percent` is computed from. A pending essay is `essay_pending` with no marks (the gate never
 * returns one today; kept so the contract holds).
 */
export function familyExamSummary(r: FamilyExamRow): FamilyExamResultSummary {
  const pending = r.essayState === 'pending';
  return {
    examId: r.examId,
    title: r.title,
    subject: r.subject,
    examDate: r.examDate,
    status: pending ? 'essay_pending' : 'graded',
    score: pending ? null : r.effectiveScore,
    totalMarks: pending ? null : r.totalMarks,
    percent: pending ? null : familyPercent(r.percentage),
    submittedAt: r.shownAt ? r.shownAt.toISOString() : null,
  };
}

export function familyExamDetail(r: FamilyExamRow, answers: FamilyAnswerRow[], gradedPaperUrls: string[]): FamilyExamDetail {
  return { ...familyExamSummary(r), answers, gradedPaperUrls };
}
