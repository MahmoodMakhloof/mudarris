import type { Selectable, Transaction } from 'kysely';
import type { DB, ExamResultsTable } from '../db/schema';

/** Every exam_results column the feed carries (not tenant_id, winning/approved submission ids or created_at). */
export const RESULT_COLS = [
  'id', 'exam_id', 'student_id', 'source', 'attempt', 'revision', 'status', 'answers', 'unknown_answer_ids', 'started_at', 'submitted_at',
  'time_taken_seconds', 'blocked_reason', 'tab_switches', 'tab_switch_count', 'off_roster', 'total_marks', 'auto_score', 'essay_score', 'score',
  'bonus_earned', 'manual_bonus', 'bonus', 'effective_score', 'percentage', 'rank', 'essay_state', 'essays_total', 'essays_graded', 'approved_by',
  'approved_at', 'family_visible', 'family_visible_at', 'updated_at',
] as const;

export type ResultRow = Selectable<Pick<ExamResultsTable, (typeof RESULT_COLS)[number]>>;

const iso = (d: Date | null): string | null => (d ? d.toISOString() : null);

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
