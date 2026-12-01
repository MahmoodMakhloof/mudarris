import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import type { AuditAction } from '../audit/audit.service';
import { zUuid } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandContext, CommandRejection } from '../sync/commands/command.types';
import { examResultId } from './exam-ids';
import { ExamResults, type GradeSnapshot } from './exam-results.service';
import { formatMarks, parseMarks, zMarks } from './marks';

const distinct = (xs: string[]) => new Set(xs).size === xs.length;

const gradeSchema = z
  .object({
    examId: zUuid,
    studentId: zUuid,
    questionId: zUuid,
    marks: zMarks,
    feedback: z.string().max(1000).nullable().optional(),
  })
  .strict();
type GradePayload = z.output<typeof gradeSchema>;

const approveSchema = z
  .object({
    examId: zUuid,
    studentIds: z.array(zUuid).min(1).max(200).refine(distinct, 'studentIds must be distinct'),
  })
  .strict();
type ApprovePayload = z.output<typeof approveSchema>;

const bonusSchema = z.object({ examId: zUuid, studentId: zUuid, bonus: zMarks }).strict();
type BonusPayload = z.output<typeof bonusSchema>;

type Skipped = { studentId: string; code: 'essays_ungraded' | 'result_not_found' };

/** essay.grade, exam_result.approve and exam_result.set_bonus: all re-derive through ExamResults. */
@Injectable()
export class EssayCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly results: ExamResults,
  ) {}

  onModuleInit(): void {
    this.commands.register({ type: 'essay.grade', permission: Permission.GradeExams, schema: gradeSchema, apply: (ctx, p) => this.grade(ctx, p) });
    this.commands.register({ type: 'exam_result.approve', permission: Permission.CreateExams, schema: approveSchema, apply: (ctx, p) => this.approve(ctx, p) });
    this.commands.register({ type: 'exam_result.set_bonus', permission: Permission.GradeExams, schema: bonusSchema, apply: (ctx, p) => this.setBonus(ctx, p) });
  }

  /**
   * Appends a grade event (id = commandId). Never refused for exam/tenant status: grading is student
   * work. Any grade_exams holder may grade: exams.essayGraders is a work list, not a lock, and is never
   * trusted for authorization. The question is checked against the exam's frozen exam_questions
   * snapshot only (T5-m2).
   */
  private async grade(ctx: CommandContext, p: GradePayload) {
    const resultId = await this.resultOf(ctx, p.examId, p.studentId, true);
    const q = await ctx.trx
      .selectFrom('exam_questions')
      .select(['type', 'marks'])
      .where('id', '=', p.questionId)
      .where('exam_id', '=', p.examId)
      .executeTakeFirst();
    if (!q || q.type !== 'essay') throw new CommandRejection('not_an_essay', 'Question is not an essay of this exam');
    if (parseMarks(p.marks) > parseMarks(q.marks)) throw new CommandRejection('marks_exceed_question', `Marks exceed the question's ${q.marks}`);

    const marks = formatMarks(parseMarks(p.marks));
    const { effective_ts } = await ctx.trx
      .insertInto('essay_grade_events')
      .values({
        id: ctx.commandId,
        tenant_id: ctx.tenantId,
        result_id: resultId,
        question_id: p.questionId,
        marks,
        feedback: p.feedback ?? null,
        client_ts: ctx.clientTs,
        // The money clamp: a fast device clock cannot jump ahead of later grades.
        effective_ts: sql<Date>`least(${ctx.clientTs}::timestamptz, date_trunc('milliseconds', now()) + interval '5 minutes')`,
        actor_id: ctx.actor.sub,
      })
      .returning('effective_ts')
      .executeTakeFirstOrThrow();

    // recompute writes exam_result.grade_changed when a family-visible (approved) result's grade changes.
    const { before } = await this.results.recompute(ctx.trx, ctx.tenantId, resultId, this.actor(ctx), 'essay.grade');
    await this.results.rerank(ctx.trx, ctx.tenantId, p.examId);
    const after = await this.results.snapshot(ctx.trx, resultId);
    await this.audit(ctx, 'essay.graded', resultId, {
      examId: p.examId,
      studentId: p.studentId,
      questionId: p.questionId,
      eventId: ctx.commandId,
      marks,
      feedback: p.feedback ?? null,
      effectiveTs: effective_ts.toISOString(),
      before,
      after,
    });
    return { entityId: resultId, data: await this.summary(ctx, resultId) };
  }

  /**
   * Approves each result whose essays are all graded (essaysGraded = essaysTotal from deriveResult,
   * so cancelled essays never block: R4) for its current winning submission. The rest are skipped.
   */
  private async approve(ctx: CommandContext, p: ApprovePayload) {
    await this.examOrThrow(ctx, p.examId);
    const approved: string[] = [];
    const skipped: Skipped[] = [];
    const changed: { studentId: string; resultId: string; submissionId: string; before: GradeSnapshot }[] = [];
    for (const studentId of p.studentIds) {
      const resultId = examResultId(p.examId, studentId);
      const r = await ctx.trx
        .selectFrom('exam_results')
        .select(['winning_submission_id', 'approved_submission_id', 'essays_total', 'essays_graded'])
        .where('id', '=', resultId)
        .where('exam_id', '=', p.examId)
        .executeTakeFirst();
      if (!r || r.winning_submission_id === null) {
        skipped.push({ studentId, code: 'result_not_found' });
        continue;
      }
      if (r.essays_graded !== r.essays_total) {
        skipped.push({ studentId, code: 'essays_ungraded' });
        continue;
      }
      approved.push(studentId);
      // Already approved for this submission: nothing to write (no seq, no audit).
      if (r.approved_submission_id === r.winning_submission_id) continue;
      await ctx.trx
        .updateTable('exam_results')
        .set({ approved_submission_id: r.winning_submission_id, approved_by: ctx.actor.sub, approved_at: sql<Date>`now()` })
        .where('id', '=', resultId)
        .execute();
      const { before } = await this.results.recompute(ctx.trx, ctx.tenantId, resultId, this.actor(ctx), 'exam_result.approve');
      changed.push({ studentId, resultId, submissionId: r.winning_submission_id, before });
    }
    if (changed.length) await this.results.rerank(ctx.trx, ctx.tenantId, p.examId);
    for (const c of changed) {
      await this.audit(ctx, 'exam_result.approved', c.resultId, {
        examId: p.examId,
        studentId: c.studentId,
        submissionId: c.submissionId,
        before: c.before,
        after: await this.results.snapshot(ctx.trx, c.resultId),
      });
    }
    return { entityId: p.examId, data: { approved, skipped } };
  }

  /** Sets the teacher bonus; the effective score stays capped to 0..totalMarks. */
  private async setBonus(ctx: CommandContext, p: BonusPayload) {
    const resultId = await this.resultOf(ctx, p.examId, p.studentId, false);
    const bonus = formatMarks(parseMarks(p.bonus));
    const cur = await ctx.trx.selectFrom('exam_results').select('manual_bonus').where('id', '=', resultId).executeTakeFirstOrThrow();
    if (cur.manual_bonus === bonus) return { entityId: resultId, data: await this.summary(ctx, resultId) };

    const before = await this.results.snapshot(ctx.trx, resultId);
    await ctx.trx.updateTable('exam_results').set({ manual_bonus: bonus }).where('id', '=', resultId).execute();
    await this.results.recompute(ctx.trx, ctx.tenantId, resultId, this.actor(ctx), 'exam_result.set_bonus');
    await this.results.rerank(ctx.trx, ctx.tenantId, p.examId);
    const after = await this.results.snapshot(ctx.trx, resultId);
    await this.audit(ctx, 'exam_result.bonus_set', resultId, {
      examId: p.examId,
      studentId: p.studentId,
      manualBonusBefore: cur.manual_bonus,
      manualBonusAfter: bonus,
      before,
      after,
    });
    return { entityId: resultId, data: await this.summary(ctx, resultId) };
  }

  /** The exam (soft-deleted included) else not_found; optionally the student likewise; then the result else result_not_found. */
  private async resultOf(ctx: CommandContext, examId: string, studentId: string, checkStudent: boolean): Promise<string> {
    await this.examOrThrow(ctx, examId);
    if (checkStudent) {
      const s = await ctx.trx.selectFrom('students').select('id').where('id', '=', studentId).executeTakeFirst();
      if (!s) throw new CommandRejection('not_found', 'Student not found');
    }
    const resultId = examResultId(examId, studentId);
    const r = await ctx.trx.selectFrom('exam_results').select('id').where('id', '=', resultId).where('exam_id', '=', examId).executeTakeFirst();
    if (!r) throw new CommandRejection('result_not_found', 'Result not found');
    return resultId;
  }

  private async examOrThrow(ctx: CommandContext, examId: string): Promise<void> {
    const e = await ctx.trx.selectFrom('exams').select('id').where('id', '=', examId).executeTakeFirst();
    if (!e) throw new CommandRejection('not_found', 'Exam not found');
  }

  private async summary(ctx: CommandContext, resultId: string) {
    const r = await ctx.trx
      .selectFrom('exam_results')
      .select(['score', 'bonus', 'effective_score', 'total_marks', 'percentage', 'essay_state', 'essays_total', 'essays_graded', 'family_visible'])
      .where('id', '=', resultId)
      .executeTakeFirstOrThrow();
    return {
      score: r.score,
      bonus: r.bonus,
      effectiveScore: r.effective_score,
      totalMarks: r.total_marks,
      percentage: r.percentage,
      essayState: r.essay_state,
      essaysTotal: r.essays_total,
      essaysGraded: r.essays_graded,
      familyVisible: r.family_visible,
    };
  }

  private actor(ctx: CommandContext) {
    return { type: 'staff' as const, id: ctx.actor.sub };
  }

  private audit(ctx: CommandContext, action: Extract<AuditAction, 'essay.graded' | 'exam_result.approved' | 'exam_result.bonus_set'>, id: string, data: object) {
    return ctx.audit.record(ctx.trx, { tenantId: ctx.tenantId, actorType: 'staff', actorId: ctx.actor.sub, action, entity: 'exam_result', entityId: id, data });
  }
}
