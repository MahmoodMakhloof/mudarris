import { createHash } from 'node:crypto';
import { Injectable, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { canonicalJson } from '../common/canonical-json';
import { isValidIsoTimestamp } from '../common/dates';
import { zUuid } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandContext, CommandRejection } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';
import { examResultId } from './exam-ids';
import { ExamResults, type SubmissionPayload } from './exam-results.service';
import type { AnswerIn } from './grading';
import { resultView, selectResults } from './result.view';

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

/**
 * The stored form of a submission: every key present (absent → null / []), so the same submission
 * always hashes the same. `numericMarkedCorrect` is a teacher's paper marking (exam_result.record_paper):
 * a device-relayed online answer can never mark itself correct, so it is stored as null here.
 */
function normalize(p: SubmitPayload): SubmissionPayload & Record<string, unknown> {
  const answers: AnswerIn[] = p.answers.map((a) => ({
    questionId: a.questionId,
    selectedOption: a.selectedOption ?? null,
    numericAnswer: a.numericAnswer ?? null,
    numericMarkedCorrect: null,
    textAnswer: a.textAnswer ?? null,
    photoIds: a.photoIds ?? [],
    answeredAt: a.answeredAt ?? null,
  }));
  return {
    examId: p.examId,
    studentId: p.studentId,
    attempt: p.attempt,
    revision: p.revision,
    status: p.status,
    answers,
    startedAt: p.startedAt,
    submittedAt: p.submittedAt ?? null,
    timeTakenSeconds: p.timeTakenSeconds ?? null,
    blockedReason: p.blockedReason ?? null,
    tabSwitches: p.tabSwitches ?? [],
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
      load: async (trx, ids) => {
        const rows = await selectResults(trx).where('id', 'in', ids).execute();
        return new Map(rows.map((r) => [r.id, resultView(r)]));
      },
    });

    this.commands.register({
      type: 'exam_result.submit',
      permission: Permission.RunExams,
      schema: submitSchema,
      apply: (ctx, p) => this.submit(ctx, p),
    });
  }

  /**
   * Student work is never refused: any tenant status, any exam status (soft-deleted included) and
   * off-roster students are accepted. Only an unknown/cross-tenant exam or student is not_found.
   */
  private async submit(ctx: CommandContext, p: SubmitPayload) {
    const exam = await ctx.trx.selectFrom('exams').select(['group_id', 'participant_student_ids']).where('id', '=', p.examId).executeTakeFirst();
    if (!exam) throw new CommandRejection('not_found', 'Exam not found');
    const student = await ctx.trx.selectFrom('students').select(['group_id']).where('id', '=', p.studentId).executeTakeFirst();
    if (!student) throw new CommandRejection('not_found', 'Student not found');

    const resultId = examResultId(p.examId, p.studentId);
    const offRoster = !exam.participant_student_ids.includes(p.studentId) && student.group_id !== exam.group_id;
    await ctx.trx
      .insertInto('exam_results')
      .values({ id: resultId, tenant_id: ctx.tenantId, exam_id: p.examId, student_id: p.studentId, off_roster: offRoster, answers: '[]', unknown_answer_ids: '[]', tab_switches: '[]' })
      .onConflict((oc) => oc.columns(['tenant_id', 'exam_id', 'student_id']).doNothing())
      .execute();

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

    const row = await ctx.trx.selectFrom('exam_results').select(['status', 'score', 'total_marks', 'percentage', 'essay_state']).where('id', '=', resultId).executeTakeFirstOrThrow();
    return {
      entityId: resultId,
      data: { status: row.status, score: row.score, totalMarks: row.total_marks, percentage: row.percentage, essayState: row.essay_state },
    };
  }

  private audit(ctx: CommandContext, action: 'exam_result.submitted' | 'exam_result.divergent_submission', id: string, data: object) {
    return ctx.audit.record(ctx.trx, { tenantId: ctx.tenantId, actorType: 'staff', actorId: ctx.actor.sub, action, entity: 'exam_result', entityId: id, data });
  }
}
