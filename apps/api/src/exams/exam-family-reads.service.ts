import { Inject, Injectable } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { CLOCK, type Clock } from '../common/clock';
import type { DB } from '../db/schema';
import type { FamilyAnswerRow, FamilyExamRow } from '../family/views/exam.view';
import { stableGetWindow, TenantStorage } from '../storage/tenant-storage';

/** submittedAt, or (a paper entry has none) the first time the result became family-visible. */
const SHOWN_AT = sql<Date | null>`coalesce(r.submitted_at, r.family_visible_at)`;
/** SHOWN_AT at millisecond precision: the sort key and the `before` cursor's precision. */
const SHOWN_MS = sql<Date | null>`date_trunc('milliseconds', coalesce(r.submitted_at, r.family_visible_at))`;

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
   * One family-visible result in detail, or null (2 queries: the result, then only `type`/`marks`
   * of its frozen questions; never content or answer keys). Answers are in exam question order;
   * answers outside the student's set are dropped. Photo URLs follow the same order.
   */
  async detail(
    trx: Transaction<DB>,
    tenantId: string,
    studentId: string,
    examId: string,
  ): Promise<{ row: FamilyExamRow; answers: FamilyAnswerRow[]; photoUrls: string[] } | null> {
    const found = await this.visible(trx, tenantId, studentId)
      .select(['r.answers', 'r.unknown_answer_ids'])
      .where('r.exam_id', '=', examId)
      .executeTakeFirst();
    if (!found) return null;
    const { answers: raw, unknown_answer_ids, ...row } = found;
    const unknown = new Set(unknown_answer_ids);
    const byId = new Map(raw.filter((a) => !unknown.has(a.questionId)).map((a) => [a.questionId, a]));
    const qs = byId.size
      ? await trx
          .selectFrom('exam_questions')
          .select(['id', 'type', 'marks', 'cancelled'])
          .where('tenant_id', '=', tenantId)
          .where('exam_id', '=', examId)
          .where('id', 'in', [...byId.keys()])
          .orderBy('position')
          .orderBy('id')
          .execute()
      : [];
    const ordered = qs.map((q) => ({ q, a: byId.get(q.id)! }));
    const answers: FamilyAnswerRow[] = ordered.map(({ q, a }) => ({
      questionId: q.id,
      kind: q.type,
      // An ungraded essay has no verdict yet; a graded one is correct only at full marks.
      correct: q.type === 'essay' && !q.cancelled && a.gradedBy === null ? null : a.isCorrect,
      marks: a.awardedMarks,
      maxMarks: q.marks,
    }));
    const urls = await this.signPhotos(tenantId, examId, studentId, ordered.flatMap(({ a }) => a.photoIds ?? []));
    return { row, answers, photoUrls: urls.map((u) => u.url) };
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
