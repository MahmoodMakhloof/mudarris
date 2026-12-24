import { createHash } from 'node:crypto';
import { Injectable, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { canonicalJson } from '../common/canonical-json';
import { isValidIsoTimestamp } from '../common/dates';
import { zUuid } from '../common/uuid';
import type { ExamStatus } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandContext, CommandRejection } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';
import { examResultId } from './exam-ids';
import { ExamResults, type SubmissionPayload } from './exam-results.service';
import type { AnswerIn } from './grading';
import { formatMarks, parseMarks, zMarks } from './marks';
import { loadResultViews } from './result.view';

const zTimestamp = z.string().refine(isValidIsoTimestamp, 'must be an ISO-8601 timestamp with offset');
const distinct = (xs: string[]) => new Set(xs).size === xs.length;

const answerSchema = z
  .object({
    questionId: zUuid,
    selectedOption: z.number().int().min(0).max(5).nullable().optional(),
    numericAnswer: z.string().max(40).nullable().optional(),
    numericMarkedCorrect: z.boolean().nullable().optional(),
    textAnswer: z.string().max(5000).nullable().optional(),
    photoIds: z.array(zUuid).max(10).refine(distinct, 'photoIds must be distinct').optional(),
    answeredAt: zTimestamp.nullable().optional(),
  })
  .strict();

const submitSchema = z
  .object({
    examId: zUuid,
    studentId: zUuid,
    attempt: z.number().int().min(0).max(20),
    revision: z.number().int().min(0).max(1_000_000),
    status: z.enum(['in_progress', 'submitted', 'timed_out', 'blocked']),
    answers: z
      .array(answerSchema)
      .max(300)
      .superRefine((as, ctx) => {
        if (!distinct(as.map((a) => a.questionId))) ctx.addIssue({ code: 'custom', message: 'questionIds must be distinct' });
      }),
    startedAt: zTimestamp,
    submittedAt: zTimestamp.nullable().optional(),
    timeTakenSeconds: z.number().int().min(0).max(86_400).nullable().optional(),
    blockedReason: z.string().max(300).nullable().optional(),
    tabSwitches: z
      .array(z.object({ ts: zTimestamp, event: z.enum(['hidden', 'visible']) }).strict())
      .max(500)
      .optional(),
  })
  .strict();
type SubmitPayload = z.output<typeof submitSchema>;

/** A teacher-entered paper sheet: only the marking a teacher reads off paper (no online-only fields). */
const paperAnswerSchema = z
  .object({
    questionId: zUuid,
    /** In the exam's original (unshuffled) option order; the device maps printed positions back via optionOrder. */
    selectedOption: z.number().int().min(0).max(5).nullable().optional(),
    numericMarkedCorrect: z.boolean().optional(),
  })
  .strict();

const paperSchema = z
  .object({
    examId: zUuid,
    studentId: zUuid,
    answers: z
      .array(paperAnswerSchema)
      .max(300)
      .superRefine((as, ctx) => {
        if (!distinct(as.map((a) => a.questionId))) ctx.addIssue({ code: 'custom', message: 'questionIds must be distinct' });
      }),
    overrideScore: zMarks.optional(),
    /** Which printed model was on the desk (1 = أ); left out for a paper in the student's own order. */
    model: z.number().int().min(1).max(26).optional(),
  })
  .strict();
type PaperPayload = z.output<typeof paperSchema>;

/** An ISO timestamp in its one canonical spelling (UTC, milliseconds, `Z`). */
const isoTs = (x: string): string => new Date(x).toISOString();
const isoOrNull = (x: string | null | undefined): string | null => (x == null ? null : isoTs(x));

/**
 * The stored, canonical form of a submission (T6-m1): every key present (absent → null / []; ids are
 * already lowercased by zUuid), every timestamp re-spelled by `new Date(x).toISOString()` and answers sorted by
 * questionId, so a re-serialised equivalent payload (another offset, key or answer order) hashes the
 * same and is a duplicate. `numericMarkedCorrect` is a teacher's paper marking
 * (exam_result.record_paper): a device-relayed online answer can never mark itself correct, so it
 * is stored as null here.
 */
function normalize(p: SubmitPayload): SubmissionPayload & Record<string, unknown> {
  const answers: AnswerIn[] = p.answers
    .map((a) => ({
      questionId: a.questionId,
      selectedOption: a.selectedOption ?? null,
      numericAnswer: a.numericAnswer ?? null,
      numericMarkedCorrect: null,
      textAnswer: a.textAnswer ?? null,
      photoIds: a.photoIds ?? [],
      answeredAt: isoOrNull(a.answeredAt),
    }))
    .sort((x, y) => (x.questionId < y.questionId ? -1 : x.questionId > y.questionId ? 1 : 0));
  return {
    examId: p.examId,
    studentId: p.studentId,
    attempt: p.attempt,
    revision: p.revision,
    status: p.status,
    answers,
    startedAt: isoTs(p.startedAt),
    submittedAt: isoOrNull(p.submittedAt),
    timeTakenSeconds: p.timeTakenSeconds ?? null,
    blockedReason: p.blockedReason ?? null,
    tabSwitches: (p.tabSwitches ?? []).map((t) => ({ ts: isoTs(t.ts), event: t.event })),
  };
}

/** exam_result.submit + the `exam_results` feed entity. */
@Injectable()
export class ResultCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
    private readonly results: ExamResults,
  ) {}

  onModuleInit(): void {
    this.feed.register({
      entity: 'exam_results',
      permission: Permission.ViewResults,
      load: (trx, ids) => loadResultViews(trx, ids),
    });

    this.commands.register({
      type: 'exam_result.submit',
      permission: Permission.RunExams,
      schema: submitSchema,
      apply: (ctx, p) => this.submit(ctx, p),
    });

    this.commands.register({
      type: 'exam_result.record_paper',
      permission: Permission.GradeExams,
      schema: paperSchema,
      apply: (ctx, p) => this.recordPaper(ctx, p),
    });
  }

  /**
   * The result row of (exam, student), created when missing, and the exam's status now (R12: stored
   * on the submission). Unknown or other-tenant exam/student → not_found. offRoster is set here and
   * re-evaluated by every recompute (T6-m2). The exam row is share-locked so a concurrent
   * exam.set_status cannot change the status between this read and the submission insert.
   */
  private async ensureResult(ctx: CommandContext, examId: string, studentId: string): Promise<{ resultId: string; examStatus: ExamStatus }> {
    const exam = await ctx.trx.selectFrom('exams').select(['group_id', 'participant_student_ids', 'status']).where('id', '=', examId).forShare().executeTakeFirst();
    if (!exam) throw new CommandRejection('not_found', 'Exam not found');
    const student = await ctx.trx.selectFrom('students').select(['group_id']).where('id', '=', studentId).executeTakeFirst();
    if (!student) throw new CommandRejection('not_found', 'Student not found');

    const resultId = examResultId(examId, studentId);
    const offRoster = !exam.participant_student_ids.includes(studentId) && student.group_id !== exam.group_id;
    await ctx.trx
      .insertInto('exam_results')
      .values({ id: resultId, tenant_id: ctx.tenantId, exam_id: examId, student_id: studentId, off_roster: offRoster, answers: '[]', unknown_answer_ids: '[]', tab_switches: '[]' })
      .onConflict((oc) => oc.columns(['tenant_id', 'exam_id', 'student_id']).doNothing())
      .execute();
    return { resultId, examStatus: exam.status };
  }

  /**
   * Student work is never refused: any tenant status, any exam status (soft-deleted included) and
   * off-roster students are accepted. Only an unknown/cross-tenant exam or student is not_found.
   */
  private async submit(ctx: CommandContext, p: SubmitPayload) {
    const { resultId, examStatus } = await this.ensureResult(ctx, p.examId, p.studentId);

    const payload = normalize(p);
    const hash = createHash('sha256').update(canonicalJson(payload), 'utf8').digest('hex');
    const stored = await ctx.trx
      .insertInto('exam_result_submissions')
      .values({
        id: ctx.commandId,
        tenant_id: ctx.tenantId,
        result_id: resultId,
        source: 'online',
        attempt: p.attempt,
        revision: p.revision,
        status: p.status,
        payload: JSON.stringify(payload),
        payload_hash: hash,
        client_ts: ctx.clientTs,
        actor_id: ctx.actor.sub,
        exam_status_at_receipt: examStatus,
      })
      .onConflict((oc) => oc.columns(['tenant_id', 'result_id', 'payload_hash']).doNothing())
      .returning('id')
      .executeTakeFirst();
    // The same submission resent (e.g. by a LAN relay under a new command id): nothing more to do.
    if (!stored) return { entityId: resultId, data: { duplicate: true } };

    const actor = { type: 'staff' as const, id: ctx.actor.sub };
    const { before } = await this.results.recompute(ctx.trx, ctx.tenantId, resultId, actor, 'exam_result.submit');
    await this.results.rerank(ctx.trx, ctx.tenantId, p.examId);
    const after = await this.results.snapshot(ctx.trx, resultId);

    const divergent = await ctx.trx
      .selectFrom('exam_result_submissions')
      .select('id')
      .where('result_id', '=', resultId)
      .where('source', '=', 'online')
      .where('attempt', '=', p.attempt)
      .where('revision', '=', p.revision)
      .where('payload_hash', '<>', hash)
      .execute();
    if (divergent.length) {
      await this.audit(ctx, 'exam_result.divergent_submission', resultId, {
        examId: p.examId,
        studentId: p.studentId,
        source: 'online',
        attempt: p.attempt,
        revision: p.revision,
        submissionId: ctx.commandId,
        payloadHash: hash,
        otherSubmissionIds: divergent.map((d) => d.id).sort(),
      });
    }
    await this.audit(ctx, 'exam_result.submitted', resultId, {
      examId: p.examId,
      studentId: p.studentId,
      submissionId: ctx.commandId,
      attempt: p.attempt,
      revision: p.revision,
      status: p.status,
      payloadHash: hash,
      before,
      after,
    });

    return { entityId: resultId, data: await this.summary(ctx, resultId) };
  }

  /**
   * A teacher-entered paper sheet, stored as a `paper` submission (attempt 0, revision = 1 + the
   * result's max paper revision: the last paper arrival wins among paper entries, status
   * `submitted`). Never overwrites a student's online work: a result whose stored winner is online
   * → result_is_online (Badawy PaperSheetOverOnlineResultException). An online submission arriving
   * later still wins (pickSubmission: online over paper). Essay marks on paper go through
   * essay.grade, so a typed overrideScore is refused when the student's set has an essay.
   * Teacher marking is the only path that stores `numericMarkedCorrect`.
   */
  private async recordPaper(ctx: CommandContext, p: PaperPayload) {
    const { resultId, examStatus } = await this.ensureResult(ctx, p.examId, p.studentId);
    // Lock the result: serialises concurrent paper entries (revision) against the online check.
    const current = await ctx.trx.selectFrom('exam_results').select(['source']).where('id', '=', resultId).forUpdate().executeTakeFirstOrThrow();
    if (current.source === 'online') throw new CommandRejection('result_is_online', "The student's online result can't be replaced by a paper sheet");

    if (p.model !== undefined && !(await this.results.studentSet(ctx.trx, p.examId, p.studentId, 0)).sameForAll) {
      throw new CommandRejection('validation_failed', 'This exam gives students different questions, so it has no printed models');
    }
    if (p.overrideScore !== undefined) {
      const { set, snapshot, paperTotal } = await this.results.studentSet(ctx.trx, p.examId, p.studentId, 0);
      const inSet = new Set([...set.questionIds, ...set.bonusIds]);
      // Cancelled essays need no grading (R4), so they never block a typed score.
      if (snapshot.some((q) => inSet.has(q.id) && q.type === 'essay' && !q.cancelled)) {
        throw new CommandRejection('typed_score_with_essays', 'Essays are graded with essay.grade; a typed score is not allowed');
      }
      // R7: a typed score above the student's total marks is a typo (a bonus covers extra marks).
      const counted = new Set(set.questionIds);
      const total =
        counted.size === 0 && paperTotal !== null
          ? parseMarks(paperTotal)
          : snapshot.filter((q) => counted.has(q.id)).reduce((t, q) => t + parseMarks(q.marks), 0n);
      if (parseMarks(p.overrideScore) > total) {
        throw new CommandRejection('marks_exceed_exam', `overrideScore exceeds the student's total marks (${formatMarks(total)})`);
      }
    }

    const { max } = await ctx.trx
      .selectFrom('exam_result_submissions')
      .select((eb) => eb.fn.max('revision').as('max'))
      .where('result_id', '=', resultId)
      .where('source', '=', 'paper')
      .executeTakeFirstOrThrow();
    const revision = (max ?? 0) + 1;

    const answers: AnswerIn[] = p.answers.map((a) => ({
      questionId: a.questionId,
      selectedOption: a.selectedOption ?? null,
      numericAnswer: null,
      numericMarkedCorrect: a.numericMarkedCorrect ?? null,
      textAnswer: null,
      photoIds: [],
      answeredAt: null,
    }));
    const overrideScore = p.overrideScore !== undefined ? formatMarks(parseMarks(p.overrideScore)) : null;
    const payload: SubmissionPayload & Record<string, unknown> = {
      examId: p.examId,
      studentId: p.studentId,
      source: 'paper',
      attempt: 0,
      revision,
      status: 'submitted',
      answers,
      overrideScore,
      startedAt: null,
      submittedAt: null,
      timeTakenSeconds: null,
      blockedReason: null,
      tabSwitches: [],
      paperModel: p.model ?? null,
    };
    // revision is in the payload, so every entry hashes uniquely (re-recording the same sheet is a new arrival).
    const hash = createHash('sha256').update(canonicalJson(payload), 'utf8').digest('hex');
    await ctx.trx
      .insertInto('exam_result_submissions')
      .values({
        id: ctx.commandId,
        tenant_id: ctx.tenantId,
        result_id: resultId,
        source: 'paper',
        attempt: 0,
        revision,
        status: 'submitted',
        payload: JSON.stringify(payload),
        payload_hash: hash,
        client_ts: ctx.clientTs,
        actor_id: ctx.actor.sub,
        exam_status_at_receipt: examStatus,
      })
      .execute();

    const actor = { type: 'staff' as const, id: ctx.actor.sub };
    const { before } = await this.results.recompute(ctx.trx, ctx.tenantId, resultId, actor, 'exam_result.record_paper');
    await this.results.rerank(ctx.trx, ctx.tenantId, p.examId);
    const after = await this.results.snapshot(ctx.trx, resultId);
    await this.audit(ctx, 'exam_result.paper_recorded', resultId, {
      examId: p.examId,
      studentId: p.studentId,
      submissionId: ctx.commandId,
      revision,
      overrideScore,
      payloadHash: hash,
      before,
      after,
    });
    return { entityId: resultId, data: { revision, ...(await this.summary(ctx, resultId)) } };
  }

  private async summary(ctx: CommandContext, resultId: string) {
    const row = await ctx.trx.selectFrom('exam_results').select(['status', 'score', 'total_marks', 'percentage', 'essay_state']).where('id', '=', resultId).executeTakeFirstOrThrow();
    return { status: row.status, score: row.score, totalMarks: row.total_marks, percentage: row.percentage, essayState: row.essay_state };
  }

  private audit(ctx: CommandContext, action: 'exam_result.submitted' | 'exam_result.divergent_submission' | 'exam_result.paper_recorded', id: string, data: object) {
    return ctx.audit.record(ctx.trx, { tenantId: ctx.tenantId, actorType: 'staff', actorId: ctx.actor.sub, action, entity: 'exam_result', entityId: id, data });
  }
}
