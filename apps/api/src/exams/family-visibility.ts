import { sql, type Transaction } from 'kysely';
import type { DB } from '../db/schema';
import type { ResultStatus } from './grading';
import { parseMarks } from './marks';

/** Result statuses a family may see (with no essay pending). */
export const FINAL_STATUSES: ReadonlySet<string> = new Set<ResultStatus>(['submitted', 'timed_out']);

/**
 * THE family-visibility rule (ExamResults.recompute, exam.set_status and exam delete all apply it):
 * a final status, no essay pending, a `finished` exam (R11: replaces R5's "not draft"; an early
 * finisher must not leak per-question results to classmates mid-exam, and a teacher testing a draft
 * must not publish to the family), and totalMarks > 0. finished → running hides results again.
 */
export function isFamilyVisible(r: { status: string | null; essayState: string; totalMarks: string }, examStatus: string): boolean {
  return (
    r.status !== null &&
    FINAL_STATUSES.has(r.status) &&
    r.essayState !== 'pending' &&
    examStatus === 'finished' &&
    parseMarks(r.totalMarks) > 0n
  );
}

/**
 * Re-applies isFamilyVisible to every result of the exam after an exam-level change (status, delete).
 * Grades are untouched; only rows whose visibility flips are written (no seq otherwise).
 * `family_visible_at` keeps the first-visible time. Returns the rows it turned visible (the 2d
 * notification point: ExamResults.refreshVisibility tells its listeners).
 */
export async function refreshFamilyVisibility(trx: Transaction<DB>, examId: string): Promise<{ shown: { id: string; studentId: string }[] }> {
  const exam = await trx.selectFrom('exams').select('status').where('id', '=', examId).executeTakeFirst();
  if (!exam) return { shown: [] };
  const rows = await trx
    .selectFrom('exam_results')
    .select(['id', 'student_id', 'status', 'essay_state', 'total_marks', 'family_visible'])
    .where('exam_id', '=', examId)
    .execute();
  const shown: { id: string; studentId: string }[] = [];
  const hide: string[] = [];
  for (const r of rows) {
    const v = isFamilyVisible({ status: r.status, essayState: r.essay_state, totalMarks: r.total_marks }, exam.status);
    if (v && !r.family_visible) shown.push({ id: r.id, studentId: r.student_id });
    if (!v && r.family_visible) hide.push(r.id);
  }
  if (shown.length) {
    await trx
      .updateTable('exam_results')
      .set({ family_visible: true, family_visible_at: sql<Date>`coalesce(family_visible_at, now())` })
      .where('id', 'in', shown.map((r) => r.id))
      .execute();
  }
  if (hide.length) await trx.updateTable('exam_results').set({ family_visible: false }).where('id', 'in', hide).execute();
  return { shown };
}
