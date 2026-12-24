import { sql, type Selectable, type Transaction } from 'kysely';
import type { DB, ExamResultsTable } from '../db/schema';

/** Every exam_results column the feed carries (not tenant_id, winning/approved submission ids or created_at). */
export const RESULT_COLS = [
  'id', 'exam_id', 'student_id', 'source', 'attempt', 'revision', 'status', 'answers', 'unknown_answer_ids', 'started_at', 'submitted_at',
  'time_taken_seconds', 'blocked_reason', 'tab_switches', 'tab_switch_count', 'paper_model', 'off_roster', 'total_marks', 'auto_score', 'essay_score', 'score',
  'bonus_earned', 'manual_bonus', 'bonus', 'effective_score', 'percentage', 'rank', 'essay_state', 'essays_total', 'essays_graded', 'approved_by',
  'approved_at', 'family_visible', 'family_visible_at', 'updated_at',
] as const;

export type ResultRow = Selectable<Pick<ExamResultsTable, (typeof RESULT_COLS)[number]>>;

const iso = (d: Date | null): string | null => (d ? d.toISOString() : null);

/**
 * R13: while an exam is not finished, a staff device (graders hold view_results during the run) must
 * not learn per-question correctness of an early finisher. Every non-essay answer loses `isCorrect`,
 * `awardedMarks` and `numericMarkedCorrect`; essays (teacher grades) and the totals are kept.
 */
export function redactAnswers(answers: ResultRow['answers'], essayIds: ReadonlySet<string>): ResultRow['answers'] {
  return answers.map((a) => (essayIds.has(a.questionId) ? a : { ...a, isCorrect: null, awardedMarks: null, numericMarkedCorrect: null }));
}

/**
 * The `exam_results` feed rows of `ids`. Results of an exam that is not `finished` carry
 * redactAnswers(...) (R13); exam.set_status re-sends every result (touchResults) when that flips.
 */
export async function loadResultViews(trx: Transaction<DB>, ids: string[]): Promise<Map<string, ResultView>> {
  const rows = await selectResults(trx).where('id', 'in', ids).execute();
  const examIds = [...new Set(rows.map((r) => r.exam_id))];
  const unfinished = examIds.length
    ? new Set((await trx.selectFrom('exams').select('id').where('id', 'in', examIds).where('status', '<>', 'finished').execute()).map((e) => e.id))
    : new Set<string>();
  const essayIds = unfinished.size
    ? new Set((await trx.selectFrom('exam_questions').select('id').where('exam_id', 'in', [...unfinished]).where('type', '=', 'essay').execute()).map((q) => q.id))
    : new Set<string>();
  return new Map(rows.map((r) => [r.id, resultView(unfinished.has(r.exam_id) ? { ...r, answers: redactAnswers(r.answers, essayIds) } : r)]));
}

/** Gives every result of the exam a new feed entry (updated_at → now(); rows already changed in this transaction are not bumped twice). */
export async function touchResults(trx: Transaction<DB>, examId: string): Promise<void> {
  await trx.updateTable('exam_results').set({ updated_at: sql<Date>`now()` }).where('exam_id', '=', examId).execute();
}

/** The result as the `exam_results` feed carries it (marks and percentage are decimal strings). */
export function resultView(r: ResultRow) {
  return {
    id: r.id,
    examId: r.exam_id,
    studentId: r.student_id,
    source: r.source,
    attempt: r.attempt,
    revision: r.revision,
    status: r.status,
    answers: r.answers,
    unknownAnswerIds: r.unknown_answer_ids,
    startedAt: iso(r.started_at),
    submittedAt: iso(r.submitted_at),
    timeTakenSeconds: r.time_taken_seconds,
    blockedReason: r.blocked_reason,
    tabSwitches: r.tab_switches,
    tabSwitchCount: r.tab_switch_count,
    paperModel: r.paper_model,
    offRoster: r.off_roster,
    totalMarks: r.total_marks,
    autoScore: r.auto_score,
    essayScore: r.essay_score,
    score: r.score,
    bonusEarned: r.bonus_earned,
    manualBonus: r.manual_bonus,
    bonus: r.bonus,
    effectiveScore: r.effective_score,
    percentage: r.percentage,
    rank: r.rank,
    essayState: r.essay_state,
    essaysTotal: r.essays_total,
    essaysGraded: r.essays_graded,
    approvedBy: r.approved_by,
    approvedAt: iso(r.approved_at),
    familyVisible: r.family_visible,
    familyVisibleAt: iso(r.family_visible_at),
    updatedAt: r.updated_at.toISOString(),
  };
}
export type ResultView = ReturnType<typeof resultView>;

/** Result rows (RLS scopes the tenant). */
export function selectResults(trx: Transaction<DB>) {
  return trx.selectFrom('exam_results').select(RESULT_COLS);
}
