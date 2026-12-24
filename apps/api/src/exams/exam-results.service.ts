import { Injectable, Logger } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { AuditService } from '../audit/audit.service';
import { canonicalJson } from '../common/canonical-json';
import { guardSavepoint } from '../common/savepoint-guard';
import type { DB } from '../db/schema';
import { type AuditActor, auditActor } from '../money/invoice-ledger.service';
import { CommandRejection } from '../sync/commands/command.types';
import { loadSnapshot } from './exam-files.service';
import { marksOnly } from './exam.view';
import { type AnswerIn, competitionRanks, deriveResult, type GradedQuestion, latestGrades, pickSubmission, type Submission } from './grading';
import { FINAL_STATUSES, isFamilyVisible, refreshFamilyVisibility } from './family-visibility';
import { formatMarks, parseMarks } from './marks';
import { sameQuestionsForAll, studentQuestionSet } from './question-set';

export type { AuditActor };

/** The grade fields grade audits carry as before/after. */
export interface GradeSnapshot {
  score: string;
  bonus: string;
  effectiveScore: string;
  totalMarks: string;
  percentage: string;
  rank: number | null;
  essayState: 'none' | 'pending' | 'approved';
}

/**
 * A family-visible result appeared or changed grade (Phase 2d hook point, C2). `shown`: family_visible
 * false -> true; `grade_changed`: visible before and after and the rank-free grade snapshot differs
 * (exactly when `exam_result.grade_changed` carries `familyVisible: true`). A hidden or newly hidden
 * result never produces one. `after` marks are normalised decimal strings.
 */
export interface ExamResultVisibleChange {
  resultId: string;
  examId: string;
  studentId: string;
  change: 'shown' | 'grade_changed';
  after: { effectiveScore: string; totalMarks: string; percentage: string };
}
/** Runs inside the command transaction (and its savepoint): its writes commit or roll back with the command. */
export type ExamResultListener = (trx: Transaction<DB>, tenantId: string, e: ExamResultVisibleChange) => Promise<void>;

/** Statuses a rank may include (with no essay pending); the same set gates family visibility. */
const FINAL = FINAL_STATUSES;

/** A result with no eligible submission (R12): every derived column back to its empty value. */
const EMPTY_RESULT = {
  source: null,
  attempt: null,
  revision: null,
  status: null,
  winning_submission_id: null,
  answers: '[]',
  unknown_answer_ids: '[]',
  started_at: null,
  submitted_at: null,
  time_taken_seconds: null,
  blocked_reason: null,
  tab_switches: '[]',
  tab_switch_count: 0,
  paper_model: null,
  total_marks: '0.00',
  auto_score: '0.00',
  essay_score: '0.00',
  score: '0.00',
  bonus_earned: '0.00',
  bonus: '0.00',
  effective_score: '0.00',
  percentage: '0.00',
  essay_state: 'none',
  essays_total: 0,
  essays_graded: 0,
  family_visible: false,
} as const;

/** numeric(7,2) reads back as "7.00"; normalise any DB marks text through bigint hundredths. */
const marks = (s: string): string => formatMarks(parseMarks(s));

/** The rank-free grade comparison (M3: rank is re-derived after recompute) shared by the audit and the listeners. */
function gradeChanged(before: GradeSnapshot, after: GradeSnapshot): boolean {
  const { rank: _b, ...b } = before;
  const { rank: _a, ...a } = after;
  void _b;
  void _a;
  return canonicalJson(a) !== canonicalJson(b);
}

type GradeRow = {
  score: string;
  bonus: string;
  effective_score: string;
  total_marks: string;
  percentage: string;
  rank: number | null;
  essay_state: 'none' | 'pending' | 'approved';
};
const snapshotOf = (r: GradeRow): GradeSnapshot => ({
  score: marks(r.score),
  bonus: r.bonus.startsWith('-') ? `-${marks(r.bonus.slice(1))}` : marks(r.bonus),
  effectiveScore: marks(r.effective_score),
  totalMarks: marks(r.total_marks),
  percentage: marks(r.percentage),
  rank: r.rank,
  essayState: r.essay_state,
});

/**
 * The results ledger: every exam_results grade column is a pure function (src/exams/grading.ts)
 * of the result's stored submissions, the exam's frozen exam_questions snapshot, the essay grade
 * events and manual_bonus. Arrival order never matters; an unchanged derivation rewrites the
 * same values, which the feed trigger ignores (no seq).
 */
@Injectable()
export class ExamResults {
  private readonly logger = new Logger(ExamResults.name);
  private readonly listeners: ExamResultListener[] = [];

  constructor(private readonly audit: AuditService) {}

  /**
   * Registered at module init (like CommandRegistry.afterApply); called in registration order. ExamsModule
   * never imports the listener's module (NotificationsModule imports ExamsModule). Each call runs in its own
   * savepoint `exam_listener` and any error is logged and swallowed: a listener never rejects, retries or
   * undoes the grade/visibility change. (A listener may nest its own guard under another savepoint name.)
   */
  onVisibleChange(listener: ExamResultListener): void {
    this.listeners.push(listener);
  }

  private async emit(trx: Transaction<DB>, tenantId: string, e: ExamResultVisibleChange): Promise<void> {
    for (const l of this.listeners) {
      await guardSavepoint(trx, this.logger, 'exam_listener', `exam result ${e.resultId} ${e.change} listener (tenant ${tenantId})`, () => l(trx, tenantId, e));
    }
  }

  /**
   * refreshFamilyVisibility + the listeners (`shown`) for every row it turned visible (exam.set_status
   * outside draft: R11, `running -> finished` publishes). Hiding never notifies.
   */
  async refreshVisibility(trx: Transaction<DB>, tenantId: string, examId: string): Promise<void> {
    const { shown } = await refreshFamilyVisibility(trx, examId);
    if (shown.length === 0 || this.listeners.length === 0) return;
    const rows = await trx
      .selectFrom('exam_results')
      .select(['id', 'effective_score', 'total_marks', 'percentage'])
      .where('id', 'in', shown.map((r) => r.id))
      .execute();
    const byId = new Map(rows.map((r) => [r.id, r]));
    for (const r of [...shown].sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))) {
      const g = byId.get(r.id)!;
      await this.emit(trx, tenantId, {
        resultId: r.id,
        examId,
        studentId: r.studentId,
        change: 'shown',
        after: { effectiveScore: marks(g.effective_score), totalMarks: marks(g.total_marks), percentage: marks(g.percentage) },
      });
    }
  }

  /**
   * Re-derives one result from its ledgers (and re-evaluates `off_roster` against the exam's current
   * group and participants, T6-m2). Submissions received while the exam was draft count only while
   * it still is (R12); with no eligible submission the result is reset to empty. When a
   * family-visible result's grade changes, audits `exam_result.grade_changed` with `reason`,
   * before/after (without rank: rerank runs after this, M3) and the after-state `familyVisible`.
   */
  async recompute(
    trx: Transaction<DB>,
    tenantId: string,
    resultId: string,
    actor: AuditActor,
    reason: string,
  ): Promise<{ before: GradeSnapshot; after: GradeSnapshot }> {
    const row = await trx
      .selectFrom('exam_results')
      .select(['id', 'exam_id', 'student_id', 'manual_bonus', 'approved_submission_id', 'family_visible', 'score', 'bonus', 'effective_score', 'total_marks', 'percentage', 'rank', 'essay_state'])
      .where('id', '=', resultId)
      .forUpdate()
      .executeTakeFirst();
    if (!row) throw new CommandRejection('result_not_found', 'Result not found');
    const before = snapshotOf(row);

    const exam = await trx.selectFrom('exams').select(['status', 'group_id', 'participant_student_ids', 'question_count', 'paper_total']).where('id', '=', row.exam_id).executeTakeFirstOrThrow();
    const student = await trx.selectFrom('students').select('group_id').where('id', '=', row.student_id).executeTakeFirst();
    const offRoster = !exam.participant_student_ids.includes(row.student_id) && student?.group_id !== exam.group_id;

    const subs = await trx
      .selectFrom('exam_result_submissions')
      .select(['id', 'source', 'attempt', 'revision', 'status', 'payload_hash', 'payload', 'exam_status_at_receipt'])
      .where('result_id', '=', resultId)
      .execute();
    const winner = pickSubmission(
      subs.map(
        (s): Submission => ({
          id: s.id,
          source: s.source,
          attempt: s.attempt,
          revision: s.revision,
          status: s.status,
          payloadHash: s.payload_hash,
          answers: (s.payload.answers ?? []) as AnswerIn[],
          overrideScore: (s.payload.overrideScore as string | undefined) ?? null,
          examStatusAtReceipt: s.exam_status_at_receipt,
        }),
      ),
      // Marks written by hand are never a try-out (R12): nothing of theirs is dropped when the exam leaves draft.
      marksOnly(exam) ? 'draft' : exam.status,
    );
    if (!winner) {
      // Nothing eligible (only draft-time submissions of an exam that left draft): an empty result.
      await trx.updateTable('exam_results').set({ ...EMPTY_RESULT, off_roster: offRoster }).where('id', '=', resultId).execute();
      const after: GradeSnapshot = { score: '0.00', bonus: '0.00', effectiveScore: '0.00', totalMarks: '0.00', percentage: '0.00', rank: before.rank, essayState: 'none' };
      await this.auditGradeChange(trx, tenantId, actor, reason, row, before, after, false);
      return { before, after };
    }
    const payload = subs.find((s) => s.id === winner.id)!.payload as SubmissionPayload;

    const { examStatus, set, snapshot, paperTotal } = await this.studentSet(trx, row.exam_id, row.student_id, winner.attempt);
    const questions = new Map<string, GradedQuestion>(
      snapshot.map((q) => [
        q.id,
        { id: q.id, type: q.type, isBonus: q.isBonus, marks: q.marks, correctOptions: q.correctOptions ?? [], acceptedAnswers: q.acceptedAnswers ?? [], cancelled: q.cancelled },
      ]),
    );
    const events = await trx
      .selectFrom('essay_grade_events')
      .select(['id', 'question_id', 'marks', 'feedback', 'actor_id', 'effective_ts'])
      .where('result_id', '=', resultId)
      .execute();
    const grades = latestGrades(
      events.map((e) => ({ id: e.id, questionId: e.question_id, marks: marks(e.marks), feedback: e.feedback, actorId: e.actor_id, effectiveTs: e.effective_ts })),
    );
    const d = deriveResult(set, questions, winner, grades, row.manual_bonus, paperTotal);

    // T7-m2: an approval covers this submission only while every essay is graded. A regrade that
    // restores a cancelled essay derives 'pending' (hidden, unranked) until it is graded; the stored
    // approval then applies again, like a later essay.grade on an approved result.
    const essayState =
      d.essaysTotal === 0 ? 'none' : row.approved_submission_id === winner.id && d.essaysGraded === d.essaysTotal ? 'approved' : 'pending';
    const visible = isFamilyVisible({ status: winner.status, essayState, totalMarks: d.totalMarks }, examStatus);
    const tabSwitches = payload.tabSwitches ?? [];
    await trx
      .updateTable('exam_results')
      .set({
        source: winner.source,
        attempt: winner.attempt,
        revision: winner.revision,
        status: winner.status,
        winning_submission_id: winner.id,
        answers: JSON.stringify(d.answers),
        unknown_answer_ids: JSON.stringify(d.unknownAnswerIds),
        started_at: payload.startedAt ?? null,
        submitted_at: payload.submittedAt ?? null,
        time_taken_seconds: payload.timeTakenSeconds ?? null,
        blocked_reason: payload.blockedReason ?? null,
        tab_switches: JSON.stringify(tabSwitches),
        tab_switch_count: tabSwitches.filter((t) => t.event === 'hidden').length,
        paper_model: payload.paperModel ?? null,
        off_roster: offRoster,
        total_marks: d.totalMarks,
        auto_score: d.autoScore,
        essay_score: d.essayScore,
        score: d.score,
        bonus_earned: d.bonusEarned,
        bonus: d.bonus,
        effective_score: d.effectiveScore,
        percentage: d.percentage,
        essay_state: essayState,
        essays_total: d.essaysTotal,
        essays_graded: d.essaysGraded,
        family_visible: visible,
        // First time visible: kept forever after (the 2d notification hook point). Set in SQL: a JS
        // Date round-trip would drop the microseconds and make every recompute a change (seq bump).
        family_visible_at: visible ? sql<Date>`coalesce(family_visible_at, now())` : sql<Date | null>`family_visible_at`,
      })
      .where('id', '=', resultId)
      .execute();

    const after: GradeSnapshot = {
      score: d.score,
      bonus: d.bonus,
      effectiveScore: d.effectiveScore,
      totalMarks: d.totalMarks,
      percentage: d.percentage,
      rank: before.rank,
      essayState,
    };
    await this.auditGradeChange(trx, tenantId, actor, reason, row, before, after, visible);
    if (visible && (!row.family_visible || gradeChanged(before, after))) {
      await this.emit(trx, tenantId, {
        resultId: row.id,
        examId: row.exam_id,
        studentId: row.student_id,
        change: row.family_visible ? 'grade_changed' : 'shown',
        after: { effectiveScore: marks(after.effectiveScore), totalMarks: marks(after.totalMarks), percentage: marks(after.percentage) },
      });
    }
    return { before, after };
  }

  /**
   * `exam_result.grade_changed` (R6) when a family-visible result's grade changes. Rank is left out
   * (M3: the exam is reranked after recompute, so the rank here would be stale); `familyVisible` is
   * the after-state (T9-m4: the 2d notifier notifies only when it is true).
   */
  private async auditGradeChange(
    trx: Transaction<DB>,
    tenantId: string,
    actor: AuditActor,
    reason: string,
    row: { id: string; exam_id: string; student_id: string; family_visible: boolean },
    before: GradeSnapshot,
    after: GradeSnapshot,
    familyVisible: boolean,
  ): Promise<void> {
    if (!row.family_visible || !gradeChanged(before, after)) return;
    const { rank: _b, ...b } = before;
    const { rank: _a, ...a } = after;
    void _b;
    void _a;
    await this.audit.record(trx, {
      tenantId,
      ...auditActor(actor),
      action: 'exam_result.grade_changed',
      entity: 'exam_result',
      entityId: row.id,
      data: { examId: row.exam_id, studentId: row.student_id, reason, before: b, after: a, familyVisible },
    });
  }

  /**
   * The student's question set for `attempt` from the exam's frozen snapshot (exam.set_questions),
   * never the live bank.
   */
  async studentSet(trx: Transaction<DB>, examId: string, studentId: string, attempt: number) {
    const exam = await trx
      .selectFrom('exams')
      .select(['status', 'questions_per_student', 'essays_per_student', 'shuffle_questions', 'shuffle_options', 'smart_students', 'bonus_student_ids', 'paper_total'])
      .where('id', '=', examId)
      .executeTakeFirstOrThrow();
    const snapshot = await loadSnapshot(trx, examId);
    const set = studentQuestionSet(
      {
        examId,
        questionsPerStudent: exam.questions_per_student,
        essaysPerStudent: exam.essays_per_student,
        shuffleQuestions: exam.shuffle_questions,
        shuffleOptions: exam.shuffle_options,
        smartStudents: exam.smart_students,
        bonusStudentIds: exam.bonus_student_ids,
      },
      snapshot.map((q) => ({
        id: q.id,
        position: q.position,
        type: q.type,
        isBonus: q.isBonus,
        // A snapshot difficulty is never null for bank questions; 'medium' keeps a null out of the hard pool.
        difficulty: q.difficulty ?? 'medium',
        optionCount: q.content.optionCount ?? 0,
        optionsInImage: q.content.optionsInImage ?? false,
      })),
      studentId,
      attempt,
    );
    const sameForAll = sameQuestionsForAll(
      { questionsPerStudent: exam.questions_per_student, essaysPerStudent: exam.essays_per_student, bonusStudentIds: exam.bonus_student_ids },
      snapshot,
    );
    return { examStatus: exam.status, set, snapshot, paperTotal: exam.paper_total, sameForAll };
  }

  /**
   * Competition ranks (grading.competitionRanks) over the exam's rankable results: status
   * submitted/timed_out with no essay pending; the rest get null. One UPDATE touching only rows
   * whose rank changes. Returns the changed result ids.
   */
  async rerank(trx: Transaction<DB>, tenantId: string, examId: string): Promise<string[]> {
    const rows = await trx
      .selectFrom('exam_results')
      .select(['id', 'status', 'essay_state', 'percentage', 'rank'])
      .where('tenant_id', '=', tenantId)
      .where('exam_id', '=', examId)
      .execute();
    const ranks = competitionRanks(
      rows.map((r) => ({ id: r.id, percentage: marks(r.percentage), rankable: r.status !== null && FINAL.has(r.status) && r.essay_state !== 'pending' })),
    );
    const changed = rows.filter((r) => r.rank !== ranks.get(r.id)).map((r) => ({ id: r.id, rank: ranks.get(r.id) ?? null }));
    if (changed.length === 0) return [];
    const updated = await sql<{ id: string }>`
      update exam_results r set rank = n.rank
      from jsonb_to_recordset(${JSON.stringify(changed)}::jsonb) as n(id uuid, rank int)
      where r.id = n.id and r.exam_id = ${examId} and r.rank is distinct from n.rank
      returning r.id`.execute(trx);
    return updated.rows.map((r) => r.id).sort();
  }

  /** recompute every result of the exam, then rerank. Returns the results whose grade snapshot changed. */
  async recomputeExam(
    trx: Transaction<DB>,
    tenantId: string,
    examId: string,
    actor: AuditActor,
    reason: string,
  ): Promise<{ studentId: string; before: GradeSnapshot; after: GradeSnapshot }[]> {
    const ids = await trx.selectFrom('exam_results').select(['id', 'student_id']).where('exam_id', '=', examId).orderBy('id').execute();
    const out: { id: string; studentId: string; before: GradeSnapshot; after: GradeSnapshot }[] = [];
    for (const r of ids) out.push({ id: r.id, studentId: r.student_id, ...(await this.recompute(trx, tenantId, r.id, actor, reason)) });
    await this.rerank(trx, tenantId, examId);
    const ranks = new Map(
      (await trx.selectFrom('exam_results').select(['id', 'rank']).where('exam_id', '=', examId).execute()).map((r) => [r.id, r.rank]),
    );
    return out
      .map((o) => ({ studentId: o.studentId, before: o.before, after: { ...o.after, rank: ranks.get(o.id) ?? null } }))
      .filter((o) => canonicalJson(o.before) !== canonicalJson(o.after));
  }

  /** The stored grade snapshot of a result (rank included). */
  async snapshot(trx: Transaction<DB>, resultId: string): Promise<GradeSnapshot> {
    const r = await trx
      .selectFrom('exam_results')
      .select(['score', 'bonus', 'effective_score', 'total_marks', 'percentage', 'rank', 'essay_state'])
      .where('id', '=', resultId)
      .executeTakeFirstOrThrow();
    return snapshotOf(r);
  }
}

/** The stored (normalised) exam_result.submit payload; paper submissions (Task 8) may omit the online fields. */
export interface SubmissionPayload {
  answers?: AnswerIn[];
  overrideScore?: string | null;
  startedAt?: string | null;
  submittedAt?: string | null;
  timeTakenSeconds?: number | null;
  blockedReason?: string | null;
  tabSwitches?: { ts: string; event: 'hidden' | 'visible' }[];
  /** Paper only: the printed model. */
  paperModel?: number | null;
}
