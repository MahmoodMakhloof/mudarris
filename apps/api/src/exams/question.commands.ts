import { Injectable, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { GRADES, STAGES, TERMS } from '../common/egypt';
import { zUuid } from '../common/uuid';
import { resolveLessonId } from '../lessons/lesson.view';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandContext, CommandRejection } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';
import { zPositiveMarks } from './marks';
import { normalizeNumeric } from './numeric-answer';
import { QUESTION_COLS, questionView } from './question.view';

const nullable = <T extends z.ZodType>(t: T) => t.nullable().optional();
const fields = {
  subject: z.string().trim().min(1).max(100),
  stage: z.enum(STAGES),
  gradeYear: z.enum(GRADES),
  term: z.enum(TERMS),
  lessonId: zUuid,
  type: z.enum(['mcq', 'numeric', 'essay']),
  text: z.string().min(1).max(5000),
  textAr: z.string().min(1).max(5000),
  imageId: zUuid,
  optionCount: z.number().int().min(2).max(6),
  options: z.array(z.string().max(500)).max(6),
  optionsAr: z.array(z.string().max(500)).max(6),
  optionsInImage: z.boolean(),
  correctOptions: z.array(z.number().int().min(0).max(5)).min(1).max(6),
  acceptedAnswers: z.array(z.string().min(1).max(40)).min(1).max(10),
  explanation: z.string().min(1).max(5000),
  explanationImageId: zUuid,
  difficulty: z.enum(['easy', 'medium', 'hard']),
  tags: z.array(z.string().min(1).max(40)).max(20),
  defaultMarks: zPositiveMarks,
};

/** The semantic content of a question (nulls and absent mean the same). */
interface Shape {
  stage: string;
  gradeYear?: string | null;
  type: 'mcq' | 'numeric' | 'essay';
  text?: string | null;
  textAr?: string | null;
  imageId?: string | null;
  optionCount?: number | null;
  options?: string[] | null;
  optionsAr?: string[] | null;
  optionsInImage?: boolean | null;
  correctOptions?: number[] | null;
  acceptedAnswers?: string[] | null;
}

/** Type coherence and limits; returns the first problem, or null. */
export function questionProblem(q: Shape): string | null {
  if (q.gradeYear && !q.gradeYear.endsWith(`_${q.stage}`)) return 'gradeYear does not belong to stage';
  if (q.text == null && q.textAr == null && q.imageId == null) return 'a question needs text, textAr or an image';
  const inImage = q.optionsInImage ?? false;
  if (q.type === 'mcq') {
    const n = q.optionCount;
    if (n == null) return 'optionCount is required for an mcq';
    const c = q.correctOptions;
    if (!c || c.length < 1 || c.length > n) return 'correctOptions must hold 1..optionCount entries';
    if (new Set(c).size !== c.length) return 'correctOptions must be distinct';
    if (c.some((i) => i < 0 || i >= n)) return 'correctOptions out of range';
    if (q.options == null) {
      if (!inImage) return 'options are required unless optionsInImage';
    } else {
      if (q.options.length !== n) return 'options must have exactly optionCount entries';
      if (!inImage && q.options.some((o) => o === '')) return 'an empty option needs optionsInImage';
    }
    if (q.optionsAr != null && q.optionsAr.length !== n) return 'optionsAr must have exactly optionCount entries';
    if (q.acceptedAnswers != null) return 'acceptedAnswers only applies to numeric questions';
    return null;
  }
  if (q.optionCount != null || q.options != null || q.optionsAr != null || q.correctOptions != null || inImage) {
    return 'option fields only apply to mcq questions';
  }
  if (q.type === 'numeric') {
    if (q.acceptedAnswers == null) return 'acceptedAnswers is required for a numeric question';
    if (q.acceptedAnswers.some((a) => normalizeNumeric(a) === null)) return 'acceptedAnswers must be plain numbers or fractions';
    return null;
  }
  return q.acceptedAnswers != null ? 'acceptedAnswers only applies to numeric questions' : null;
}

const refineCoherence = (q: Shape, ctx: z.RefinementCtx) => {
  const p = questionProblem(q);
  if (p) ctx.addIssue({ code: 'custom', message: p });
};

const createSchema = z
  .object({
    id: zUuid,
    subject: fields.subject,
    stage: fields.stage,
    type: fields.type,
    difficulty: fields.difficulty,
    gradeYear: nullable(fields.gradeYear),
    term: nullable(fields.term),
    lessonId: nullable(fields.lessonId),
    text: nullable(fields.text),
    textAr: nullable(fields.textAr),
    imageId: nullable(fields.imageId),
    optionCount: nullable(fields.optionCount),
    options: nullable(fields.options),
    optionsAr: nullable(fields.optionsAr),
    optionsInImage: fields.optionsInImage.optional(),
    correctOptions: nullable(fields.correctOptions),
    acceptedAnswers: nullable(fields.acceptedAnswers),
    explanation: nullable(fields.explanation),
    explanationImageId: nullable(fields.explanationImageId),
    tags: fields.tags.optional(),
    defaultMarks: fields.defaultMarks.optional(),
  })
  .strict()
  .superRefine(refineCoherence);

const patchFields = z
  .object({
    subject: fields.subject,
    stage: fields.stage,
    type: fields.type,
    difficulty: fields.difficulty,
    gradeYear: fields.gradeYear.nullable(),
    term: fields.term.nullable(),
    lessonId: fields.lessonId.nullable(),
    text: fields.text.nullable(),
    textAr: fields.textAr.nullable(),
    imageId: fields.imageId.nullable(),
    optionCount: fields.optionCount.nullable(),
    options: fields.options.nullable(),
    optionsAr: fields.optionsAr.nullable(),
    optionsInImage: fields.optionsInImage,
    correctOptions: fields.correctOptions.nullable(),
    acceptedAnswers: fields.acceptedAnswers.nullable(),
    explanation: fields.explanation.nullable(),
    explanationImageId: fields.explanationImageId.nullable(),
    tags: fields.tags,
    defaultMarks: fields.defaultMarks,
  })
  .partial()
  .strict()
  .refine((f) => Object.values(f).some((v) => v !== undefined), 'at least one field is required');
const patchSchema = z.object({ id: zUuid, fields: patchFields }).strict();

const json = (v: unknown) => (v == null ? null : JSON.stringify(v));

/** question.create / question.patch + the `question_bank` feed entity (question delete lives in entity.delete). */
@Injectable()
export class QuestionCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
  ) {}

  onModuleInit(): void {
    this.feed.register({
      entity: 'question_bank',
      permission: Permission.CreateExams,
      load: async (trx, ids) => {
        const rows = await trx.selectFrom('question_bank').select(QUESTION_COLS).where('id', 'in', ids).execute();
        return new Map(rows.map((r) => [r.id, questionView(r)]));
      },
    });

    this.commands.register({
      type: 'question.create',
      permission: Permission.CreateExams,
      schema: createSchema,
      apply: async (ctx, p) => {
        const exists = await ctx.trx.selectFrom('question_bank').select('id').where('id', '=', p.id).executeTakeFirst();
        if (exists) throw new CommandRejection('already_exists', 'Question already exists');
        const lessonId = await this.lessonOf(ctx, p.lessonId ?? null);
        const row = await ctx.trx
          .insertInto('question_bank')
          .values({
            id: p.id,
            tenant_id: ctx.tenantId,
            subject: p.subject,
            stage: p.stage,
            grade_year: p.gradeYear ?? null,
            term: p.term ?? null,
            lesson_id: lessonId,
            type: p.type,
            text: p.text ?? null,
            text_ar: p.textAr ?? null,
            image_id: p.imageId ?? null,
            option_count: p.optionCount ?? null,
            options: json(p.options),
            options_ar: json(p.optionsAr),
            options_in_image: p.optionsInImage ?? false,
            correct_options: json(p.correctOptions),
            accepted_answers: json(p.acceptedAnswers),
            explanation: p.explanation ?? null,
            explanation_image_id: p.explanationImageId ?? null,
            difficulty: p.difficulty,
            ...(p.tags ? { tags: JSON.stringify(p.tags) } : {}),
            ...(p.defaultMarks ? { default_marks: p.defaultMarks } : {}),
          })
          .returning(QUESTION_COLS)
          .executeTakeFirstOrThrow();
        await this.audit(ctx, 'question.created', p.id, { after: questionView(row) });
        return { entityId: p.id };
      },
    });

    this.commands.register({
      type: 'question.patch',
      permission: Permission.CreateExams,
      schema: patchSchema,
      apply: async (ctx, p) => {
        const cur = await ctx.trx.selectFrom('question_bank').select(QUESTION_COLS).where('id', '=', p.id).executeTakeFirst();
        if (!cur) throw new CommandRejection('not_found', 'Question not found');
        if (cur.deleted_at) throw new CommandRejection('entity_deleted', 'Question was deleted');
        const before = questionView(cur);
        const f = p.fields;
        const pick = <K extends keyof typeof f & keyof typeof before>(k: K) => (f[k] !== undefined ? f[k] : before[k]);
        const next = {
          subject: f.subject ?? before.subject,
          stage: f.stage ?? before.stage,
          gradeYear: pick('gradeYear'),
          term: pick('term'),
          lessonId: pick('lessonId'),
          type: f.type ?? before.type,
          text: pick('text'),
          textAr: pick('textAr'),
          imageId: pick('imageId'),
          optionCount: pick('optionCount'),
          options: pick('options'),
          optionsAr: pick('optionsAr'),
          optionsInImage: f.optionsInImage ?? before.optionsInImage,
          correctOptions: pick('correctOptions'),
          acceptedAnswers: pick('acceptedAnswers'),
          explanation: pick('explanation'),
          explanationImageId: pick('explanationImageId'),
          difficulty: f.difficulty ?? before.difficulty,
          tags: f.tags ?? before.tags,
          defaultMarks: f.defaultMarks ?? before.defaultMarks,
        };
        const problem = questionProblem(next);
        if (problem) throw new CommandRejection('validation_failed', problem);
        const lessonId = f.lessonId !== undefined ? await this.lessonOf(ctx, f.lessonId) : next.lessonId;
        const row = await ctx.trx
          .updateTable('question_bank')
          .set({
            subject: next.subject,
            stage: next.stage,
            grade_year: next.gradeYear,
            term: next.term,
            lesson_id: lessonId,
            type: next.type,
            text: next.text,
            text_ar: next.textAr,
            image_id: next.imageId,
            option_count: next.optionCount,
            options: json(next.options),
            options_ar: json(next.optionsAr),
            options_in_image: next.optionsInImage,
            correct_options: json(next.correctOptions),
            accepted_answers: json(next.acceptedAnswers),
            explanation: next.explanation,
            explanation_image_id: next.explanationImageId,
            difficulty: next.difficulty,
            tags: JSON.stringify(next.tags),
            default_marks: next.defaultMarks,
          })
          .where('id', '=', p.id)
          .returning(QUESTION_COLS)
          .executeTakeFirstOrThrow();
        await this.audit(ctx, 'question.patched', p.id, { before, after: questionView(row) });
        return { entityId: p.id };
      },
    });
  }

  /** Canonical lesson id (R15 aliases resolved); not_found when the tenant has no such lesson. */
  private async lessonOf(ctx: CommandContext, sent: string | null): Promise<string | null> {
    if (sent === null) return null;
    const { id } = await resolveLessonId(ctx.trx, sent);
    const lesson = await ctx.trx.selectFrom('lessons').select('id').where('id', '=', id).executeTakeFirst();
    if (!lesson) throw new CommandRejection('not_found', 'Lesson not found');
    return id;
  }

  private audit(ctx: CommandContext, action: 'question.created' | 'question.patched', id: string, data: object) {
    return ctx.audit.record(ctx.trx, { tenantId: ctx.tenantId, actorType: 'staff', actorId: ctx.actor.sub, action, entity: 'question', entityId: id, data });
  }
}
