import { Inject, Injectable } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { CLOCK, type Clock } from '../common/clock';
import type { DB } from '../db/schema';
import type { FamilyAnswerRow, FamilyExamRow } from '../family/views/exam.view';
import { stableGetWindow, TenantStorage } from '../storage/tenant-storage';
import { type AnswerOut, latestGrades } from './grading';
import { formatMarks, parseMarks } from './marks';
import { paperModelSeed, studentQuestionSet } from './question-set';

/** submittedAt, or (a paper entry has none) the first time the result became family-visible. */
const SHOWN_AT = sql<Date | null>`coalesce(r.submitted_at, r.family_visible_at)`;
/** SHOWN_AT at millisecond precision: the sort key and the `before` cursor's precision. */
const SHOWN_MS = sql<Date | null>`date_trunc('milliseconds', coalesce(r.submitted_at, r.family_visible_at))`;

/** Whether the student put anything down (a mark the teacher made on paper counts). */
const hasAnswer = (a: AnswerOut): boolean =>
  a.selectedOption !== null || (a.numericAnswer ?? '') !== '' || a.numericMarkedCorrect !== null || (a.textAnswer ?? '') !== '' || a.photoIds.length > 0;

/**
 * THE single family gate over exam results (Phase 2e routes must call this and never read
 * exam_results around it). Only `family_visible` rows exist for a family; that flag is derived by
 * isFamilyVisible (src/exams/family-visibility.ts): final status, no essay pending (approval
 * gating), a finished exam (R11), totalMarks > 0. Every method returns family shapes only, never
 * the staff ResultView (M1).
 *
 * Signed URLs returned here go into ETag'd family bodies, so they use stableGetWindow (R1): the
 * same URL for every read inside the hour, valid at least 300 s after any read.
 */
@Injectable()
export class ExamFamilyReads {
  constructor(
    private readonly storage: TenantStorage,
    @Inject(CLOCK) private readonly clock: Clock,
  ) {}

  /**
   * The student's family-visible results joined with their exams, newest first by `shownAt`
   * (submittedAt, or the first-visible time for a paper entry) truncated to milliseconds (the
   * precision the API returns and `before` is compared at), then exam id. `before` is an exclusive
   * cursor. A page never ends inside a tie: when it fills, the rows sharing the last row's ms
   * `shownAt` are appended (so `limit` may be exceeded), because the next `before` cursor would skip
   * them (one command batch makes several results visible at the same `now()`). One query, plus one
   * when the page is full, unless `splitTies` (a single latest row needs no cursor).
   */
  async summaries(
    trx: Transaction<DB>,
    tenantId: string,
    studentId: string,
    opts: { limit: number; before?: string; splitTies?: boolean },
  ): Promise<FamilyExamRow[]> {
    let q = this.visible(trx, tenantId, studentId);
    if (opts.before) q = q.where(sql<boolean>`${SHOWN_MS} < ${opts.before}::timestamptz`);
    const rows = await q.orderBy(sql`${SHOWN_MS} desc nulls last`).orderBy('r.exam_id').limit(opts.limit).execute();
    const last = rows[rows.length - 1];
    if (opts.splitTies || rows.length < opts.limit || !last?.shownAt) return rows;
    const ties = await this.visible(trx, tenantId, studentId)
      .where(sql<boolean>`${SHOWN_MS} = ${last.shownAt.toISOString()}::timestamptz`)
      .where('r.exam_id', '>', last.examId)
      .orderBy('r.exam_id')
      .execute();
    return [...rows, ...ties];
  }

  /**
   * One family-visible result in detail, or null (2 queries: the result, then the frozen questions
   * without their content or answer keys; a third only for an essay marked on paper). The answers are
   * the student's own paper: every question of their set, in the order they saw it, numbered from 1,
   * and a question left blank is there too. Answers outside the set are dropped. A mark the teacher
   * typed for the whole paper has no questions behind it, so only what was entered is shown. Photo
   * URLs follow the same order.
   */
  async detail(
    trx: Transaction<DB>,
    tenantId: string,
    studentId: string,
    examId: string,
  ): Promise<{ row: FamilyExamRow; answers: FamilyAnswerRow[]; photoUrls: string[] } | null> {
    const found = await this.visible(trx, tenantId, studentId)
      .select(['r.id', 'r.source', 'r.attempt', 'r.paper_model', 'r.answers', 'r.unknown_answer_ids'])
      .select(['e.questions_per_student', 'e.essays_per_student', 'e.shuffle_questions', 'e.smart_students', 'e.bonus_student_ids'])
      .select((eb) =>
        eb
          .selectFrom('exam_result_submissions as s')
          .select(sql<string | null>`s.payload->>'overrideScore'`.as('typed'))
          .whereRef('s.id', '=', 'r.winning_submission_id')
          .whereRef('s.tenant_id', '=', 'r.tenant_id')
          .as('typedScore'),
      )
      .where('r.exam_id', '=', examId)
      .executeTakeFirst();
    if (!found) return null;
    const {
      id: resultId, source, attempt, paper_model, answers: raw, unknown_answer_ids, typedScore,
      questions_per_student, essays_per_student, shuffle_questions, smart_students, bonus_student_ids, ...row
    } = found;
    const unknown = new Set(unknown_answer_ids);
    const byId = new Map(raw.filter((a) => !unknown.has(a.questionId)).map((a) => [a.questionId, a]));
    const qs = await trx
      .selectFrom('exam_questions')
      .select(['id', 'position', 'type', 'is_bonus', 'marks', 'difficulty', 'cancelled'])
      .where('tenant_id', '=', tenantId)
      .where('exam_id', '=', examId)
      .execute();
    const set = studentQuestionSet(
      {
        examId,
        questionsPerStudent: questions_per_student,
        essaysPerStudent: essays_per_student,
        shuffleQuestions: shuffle_questions,
        // The order of the options changes no number, and reading it would need the content.
        shuffleOptions: false,
        smartStudents: smart_students,
        bonusStudentIds: bonus_student_ids,
      },
      qs.map((q) => ({
        id: q.id, position: q.position, type: q.type, isBonus: q.is_bonus, difficulty: q.difficulty ?? 'medium', optionCount: 0, optionsInImage: false,
      })),
      // A photocopied model has its own order, whoever sat with it.
      paper_model === null ? studentId : paperModelSeed(examId, paper_model),
      attempt ?? 0,
    );
    const questions = new Map(qs.map((q) => [q.id, q]));
    const paper = [...set.questionIds, ...set.bonusIds].map((id, i) => ({ q: questions.get(id)!, number: i + 1, a: byId.get(id) }));
    const shown = typedScore === null ? paper : paper.filter((p) => p.a);
    const loose = shown.some((p) => !p.a && p.q.type === 'essay' && !p.q.cancelled) ? await this.essayMarks(trx, resultId) : null;
    const answers: FamilyAnswerRow[] = shown.map(({ q, number, a }) => {
      const essay = q.type === 'essay' && !q.cancelled;
      const base = { questionId: q.id, number, kind: q.type, maxMarks: q.marks };
      if (a) {
        return {
          ...base,
          // An essay on paper is on the paper; anything else says itself whether it was left blank.
          answered: (essay && source === 'paper') || hasAnswer(a),
          // An ungraded essay has no verdict yet; a graded one is correct only at full marks.
          correct: essay && a.gradedBy === null ? null : a.isCorrect,
          marks: a.awardedMarks,
          note: essay ? a.feedback : null,
        };
      }
      if (essay) {
        const g = loose?.get(q.id);
        const full = parseMarks(q.marks);
        const given = g ? parseMarks(g.marks) : null;
        const earned = given === null ? null : given < full ? given : full;
        return {
          ...base,
          answered: source === 'paper',
          correct: earned === null ? null : earned === full,
          marks: earned === null ? null : formatMarks(earned),
          note: g?.feedback ?? null,
        };
      }
      // A cancelled question gives its marks to everybody, answered or not.
      return { ...base, answered: false, correct: q.cancelled, marks: q.cancelled ? q.marks : '0.00', note: null };
    });
    const urls = await this.signPhotos(tenantId, examId, studentId, shown.flatMap(({ a }) => a?.photoIds ?? []));
    return { row, answers, photoUrls: urls.map((u) => u.url) };
  }

  /** The latest mark of each essay of a result: an essay corrected on paper has a mark and no stored answer. */
  private async essayMarks(trx: Transaction<DB>, resultId: string) {
    const rows = await trx
      .selectFrom('essay_grade_events')
      .select(['id', 'question_id', 'marks', 'feedback', 'actor_id', 'effective_ts'])
      .where('result_id', '=', resultId)
      .execute();
    return latestGrades(
      rows.map((e) => ({ id: e.id, questionId: e.question_id, marks: e.marks, feedback: e.feedback, actorId: e.actor_id, effectiveTs: e.effective_ts })),
    );
  }

  /**
   * Phase 2d daily summary: family-visible results of `studentIds` whose first-visible time
   * (`family_visible_at`) falls on the local calendar `date` in IANA zone `tz`, grouped by student,
   * oldest first. Same gate as the family routes (a result hidden again is never returned, even if
   * its first-visible time is on `date`). One query; the trx's RLS context is the tenant.
   */
  async visibleOnDay(
    trx: Transaction<DB>,
    studentIds: string[],
    date: string,
    tz: string,
  ): Promise<Map<string, { examTitle: string; score: string; total: string }[]>> {
    const out = new Map<string, { examTitle: string; score: string; total: string }[]>();
    if (studentIds.length === 0) return out;
    const rows = await this.gate(trx)
      .select(['r.student_id as studentId', 'e.title as examTitle', 'r.effective_score as score', 'r.total_marks as total'])
      .where(sql<boolean>`r.student_id = any(${studentIds}::uuid[])`)
      // Local midnight to local midnight in `tz` (sargable on family_visible_at, DST-correct).
      .where(sql<boolean>`r.family_visible_at >= (${date}::date)::timestamp at time zone ${tz}`)
      .where(sql<boolean>`r.family_visible_at < (${date}::date + 1)::timestamp at time zone ${tz}`)
      .orderBy('r.family_visible_at')
      .orderBy('r.exam_id')
      .execute();
    for (const { studentId, ...line } of rows) {
      const list = out.get(studentId) ?? [];
      list.push(line);
      out.set(studentId, list);
    }
    return out;
  }

  /** The gate: family-visible results joined with their exam. Every family read starts here. */
  private gate(trx: Transaction<DB>) {
    return trx
      .selectFrom('exam_results as r')
      .innerJoin('exams as e', (j) => j.onRef('e.id', '=', 'r.exam_id').onRef('e.tenant_id', '=', 'r.tenant_id'))
      .where('r.family_visible', '=', true);
  }

  /** Family-visible results of the student, joined with their exam (family columns only). */
  private visible(trx: Transaction<DB>, tenantId: string, studentId: string) {
    return this.gate(trx)
      .select([
        'r.exam_id as examId',
        'e.title',
        'e.subject',
        sql<string>`to_char(e.exam_date, 'YYYY-MM-DD')`.as('examDate'),
        'r.status',
        'r.essay_state as essayState',
        'r.effective_score as effectiveScore',
        'r.total_marks as totalMarks',
        'r.percentage',
        SHOWN_AT.as('shownAt'),
      ])
      .where('r.tenant_id', '=', tenantId)
      .where('r.student_id', '=', studentId);
  }

  /** Stable (hour-bucketed) signed GETs, in the given order. */
  private signPhotos(tenantId: string, examId: string, studentId: string, photoIds: string[]): Promise<{ url: string; expiresAt: string }[]> {
    const window = stableGetWindow(this.clock());
    return Promise.all(photoIds.map((photoId) => this.storage.getUrl(tenantId, this.storage.answerPhotoKey(tenantId, examId, studentId, photoId), window)));
  }
}
