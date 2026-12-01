import type { Transaction } from 'kysely';
import type { DB } from '../db/schema';
import type { FamilyContext } from './family-auth.guard';

export const FAMILY_EXAMS_SOURCE = Symbol('FAMILY_EXAMS_SOURCE');

export interface FamilyExamResultSummary {
  examId: string;
  title: string;
  subject: string | null;
  examDate: string | null;
  status: 'graded' | 'essay_pending' | 'absent';
  /** Marks, not money: allowed in student scope. */
  score: string | null;
  totalMarks: string | null;
  percent: number | null;
  submittedAt: string | null;
}

export interface FamilyExamDetail extends FamilyExamResultSummary {
  answers: { questionId: string; kind: 'mcq' | 'numeric' | 'essay'; correct: boolean | null; marks: string | null; maxMarks: string | null }[];
  /** Signed GETs of the answer photos, stable within the UTC hour (R1: the ETag is a body hash); [] when none. */
  gradedPaperUrls: string[];
}

/**
 * Contract for the source. FamilyModule binds FAMILY_EXAMS_SOURCE to Phase 2c's FamilyExamsAdapter
 * (src/exams/family-exams.source.ts, over the ExamFamilyReads gate):
 * - must filter by `f.studentId` (and `f.tenantId`);
 * - must return pending-essay rows only as `essay_pending`, never with a score;
 * - must not return exam questions or answer keys beyond `correct`;
 * - lists are newest first (by `submittedAt`); `before` is an ISO `submittedAt` cursor (exclusive).
 */
export interface FamilyExamsSource {
  list(trx: Transaction<DB>, f: FamilyContext, opts: { limit: number; before?: string }): Promise<FamilyExamResultSummary[]>;
  /** null becomes 404 not_found. */
  detail(trx: Transaction<DB>, f: FamilyContext, examId: string): Promise<FamilyExamDetail | null>;
  /** For the home screen. */
  latest(trx: Transaction<DB>, f: FamilyContext): Promise<FamilyExamResultSummary | null>;
}
