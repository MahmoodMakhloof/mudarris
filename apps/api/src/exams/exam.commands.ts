import { Injectable, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { canonicalJson } from '../common/canonical-json';
import { isValidIsoDate } from '../common/dates';
import { TERMS } from '../common/egypt';
import { zUuid } from '../common/uuid';
import type { ExamQuestionContent } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { type CommandContext, CommandRejection } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';
import { examQuestionId } from './exam-ids';
import { buildExamFile, examSummary, loadSnapshot, type SnapshotQuestion } from './exam-files.service';
import { ExamResults } from './exam-results.service';
import { type ExamView, examView, marksOnly, selectExams } from './exam.view';
import { touchResults } from './result.view';
import { formatMarks, parseMarks, zPositiveMarks } from './marks';
import { normalizeNumeric } from './numeric-answer';

const distinct = (xs: string[]) => new Set(xs).size === xs.length;
const studentList = z.array(zUuid).max(500).refine(distinct, 'ids must be distinct');

const settingFields = {
  shuffleQuestions: z.boolean(),
  shuffleOptions: z.boolean(),
  allowBack: z.boolean(),
  questionsPerStudent: z.number().int().min(1).max(300).nullable(),
  essaysPerStudent: z.number().int().min(0).max(300).nullable(),
  participantStudentIds: studentList,
  smartStudents: z
    .array(z.object({ studentId: zUuid, hardCount: z.number().int().min(0).max(300).nullable().optional() }).strict())
    .max(200)
    .refine((xs) => distinct(xs.map((x) => x.studentId)), 'studentIds must be distinct'),
  bonusStudentIds: studentList,
  showWrongAnswersStudentIds: studentList,
  essayGraders: z
    .array(z.object({ staffId: zUuid, questionIds: z.array(zUuid).max(300).refine(distinct, 'questionIds must be distinct') }).strict())
    .max(20)
    .refine((xs) => distinct(xs.map((x) => x.staffId)), 'staffIds must be distinct'),
};
const basicFields = {
  kind: z.enum(['online', 'paper']),
  groupId: zUuid,
  title: z.string().trim().min(1).max(200),
  subject: z.string().trim().min(1).max(100),
  term: z.enum(TERMS).nullable(),
  examDate: z.string().refine(isValidIsoDate, 'must be a date like "2026-12-10"'),
  durationMinutes: z.number().int().min(1).max(600),
  /** What a paper exam without questions is marked out of. */
  paperTotal: zPositiveMarks.nullable(),
};

const createSchema = z
  .object({
    id: zUuid,
    kind: basicFields.kind,
    groupId: basicFields.groupId,
    title: basicFields.title,
    subject: basicFields.subject,
    term: basicFields.term.optional(),
    examDate: basicFields.examDate,
    durationMinutes: basicFields.durationMinutes,
    paperTotal: basicFields.paperTotal.optional(),
    settings: z.object(settingFields).partial().strict().optional(),
  })
  .strict()
  .refine((p) => p.kind === 'paper' || p.paperTotal == null, { path: ['paperTotal'], message: 'only a paper exam has a typed total' });

const patchSchema = z
  .object({
    id: zUuid,
    fields: z
      .object({ ...basicFields, ...settingFields })
      .partial()
      .strict()
      .refine((f) => Object.values(f).some((v) => v !== undefined), 'at least one field is required'),
  })
  .strict();
type PatchFields = z.output<typeof patchSchema>['fields'];

const setQuestionsSchema = z
  .object({
    examId: zUuid,
    questions: z
      .array(z.object({ bankQuestionId: zUuid, marks: zPositiveMarks.optional(), bonus: z.boolean().optional() }).strict())
      .max(300)
      .refine((qs) => distinct(qs.map((q) => q.bankQuestionId)), 'bankQuestionIds must be distinct'),
  })
  .strict();

const regradeSchema = z
  .object({
    examId: zUuid,
    questionId: zUuid,
    action: z.enum(['set_key', 'cancel', 'restore']),
    correctOptions: z.array(z.number().int().min(0).max(5)).min(1).max(6).optional(),
    acceptedAnswers: z.array(z.string().min(1).max(40)).min(1).max(10).optional(),
  })
  .strict()
  .superRefine((p, ctx) => {
    const keys = (p.correctOptions !== undefined ? 1 : 0) + (p.acceptedAnswers !== undefined ? 1 : 0);
    if (p.action === 'set_key' && keys !== 1) ctx.addIssue({ code: 'custom', message: 'set_key needs exactly one of correctOptions, acceptedAnswers' });
    if (p.action !== 'set_key' && keys !== 0) ctx.addIssue({ code: 'custom', message: `${p.action} takes no answer key` });
  });
type RegradePayload = z.output<typeof regradeSchema>;

const STATUSES = ['draft', 'ready', 'running', 'paused', 'finished'] as const;
type Status = (typeof STATUSES)[number] | 'deleted';
const setStatusSchema = z.object({ examId: zUuid, status: z.enum(STATUSES) }).strict();

/** Allowed lifecycle moves (paper exams may also go ready -> finished, and marks written by hand straight to finished). */
const TRANSITIONS: Record<Status, readonly Status[]> = {
  draft: ['ready'],
  ready: ['draft', 'running'],
  running: ['paused', 'finished'],
  paused: ['running', 'finished'],
  finished: ['running'],
  deleted: [],
};

/** Fields whose change re-derives the exam's existing results (question sets, scoring or roster; I3, T6-m2). */
const RESULT_FIELDS = ['groupId', 'questionsPerStudent', 'essaysPerStudent', 'smartStudents', 'bonusStudentIds', 'shuffleQuestions', 'shuffleOptions', 'participantStudentIds', 'paperTotal'] as const;

/** Fields that change which questions a student gets: frozen once the exam leaves draft/ready. */
const LOCKED_FIELDS = ['kind', 'questionsPerStudent', 'essaysPerStudent', 'smartStudents', 'bonusStudentIds', 'shuffleQuestions', 'shuffleOptions'] as const;
const EDITABLE = new Set<Status>(['draft', 'ready']);

const COLUMNS: Record<keyof PatchFields, string> = {
  kind: 'kind',
  groupId: 'group_id',
  title: 'title',
  subject: 'subject',
  term: 'term',
  examDate: 'exam_date',
  durationMinutes: 'duration_minutes',
  paperTotal: 'paper_total',
  shuffleQuestions: 'shuffle_questions',
  shuffleOptions: 'shuffle_options',
  allowBack: 'allow_back',
  questionsPerStudent: 'questions_per_student',
  essaysPerStudent: 'essays_per_student',
  participantStudentIds: 'participant_student_ids',
  smartStudents: 'smart_students',
  bonusStudentIds: 'bonus_student_ids',
  showWrongAnswersStudentIds: 'show_wrong_answers_student_ids',
  essayGraders: 'essay_graders',
};
const JSON_FIELDS = new Set(['participantStudentIds', 'smartStudents', 'bonusStudentIds', 'showWrongAnswersStudentIds', 'essayGraders']);

type Settings = Partial<Pick<PatchFields, keyof typeof settingFields>>;

/** smartStudents with hardCount always present (null when omitted), so stored values compare stably. */
const normalize = (f: Settings): Settings =>
  f.smartStudents ? { ...f, smartStudents: f.smartStudents.map((s) => ({ studentId: s.studentId, hardCount: s.hardCount ?? null })) } : f;

/** exam.create / exam.patch / exam.set_questions / exam.set_status / exam.regrade + the `exams` feed entity (delete lives in entity.delete). */
@Injectable()
export class ExamCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
    private readonly results: ExamResults,
  ) {}

  onModuleInit(): void {
    this.feed.register({
      entity: 'exams',
      permission: Permission.ViewExams,
      load: async (trx, ids) => {
        const rows = await selectExams(trx).where('id', 'in', ids).execute();
        return new Map(rows.map((r) => [r.id, examView(r)]));
      },
    });

    this.commands.register({
      type: 'exam.create',
      permission: Permission.CreateExams,
      schema: createSchema,
      apply: async (ctx, p) => {
        const exists = await ctx.trx.selectFrom('exams').select('id').where('id', '=', p.id).executeTakeFirst();
        if (exists) throw new CommandRejection('already_exists', 'Exam already exists');
        await this.assertGroup(ctx, p.groupId);
        const s = normalize(p.settings ?? {});
        await this.assertReferences(ctx, s);
        const set: Record<string, unknown> = {};
        for (const [k, v] of Object.entries(s)) if (v !== undefined) set[COLUMNS[k as keyof PatchFields]] = JSON_FIELDS.has(k) ? JSON.stringify(v) : v;
        await ctx.trx
          .insertInto('exams')
          .values({
            id: p.id,
            tenant_id: ctx.tenantId,
            group_id: p.groupId,
            kind: p.kind,
            title: p.title,
            subject: p.subject,
            term: p.term ?? null,
            exam_date: p.examDate,
            duration_minutes: p.durationMinutes,
            paper_total: p.paperTotal ?? null,
            questions_per_student: null,
            essays_per_student: null,
            questions_hash: null,
            essays_hash: null,
            participant_student_ids: '[]',
            smart_students: '[]',
            bonus_student_ids: '[]',
            show_wrong_answers_student_ids: '[]',
            essay_graders: '[]',
            ...set,
          })
          .execute();
        await this.audit(ctx, 'exam.created', p.id, { after: await this.view(ctx, p.id) });
        return { entityId: p.id };
      },
    });

    this.commands.register({
      type: 'exam.patch',
      permission: Permission.CreateExams,
      schema: patchSchema,
      apply: async (ctx, p) => {
        const before = await this.viewOrNull(ctx, p.id);
        if (!before) throw new CommandRejection('not_found', 'Exam not found');
        if (before.status === 'deleted') throw new CommandRejection('entity_deleted', 'Exam was deleted');
        const f = normalize(p.fields) as PatchFields;
        if (!EDITABLE.has(before.status)) {
          const changed = LOCKED_FIELDS.find((k) => f[k] !== undefined && canonicalJson(f[k]) !== canonicalJson(before[k]));
          if (changed) throw new CommandRejection('exam_locked', `${changed} cannot change once the exam has started`);
        }
        if (f.groupId !== undefined && f.groupId !== before.groupId) await this.assertGroup(ctx, f.groupId);
        await this.assertReferences(ctx, f);
        const set: Record<string, unknown> = {};
        for (const [k, v] of Object.entries(f)) if (v !== undefined) set[COLUMNS[k as keyof PatchFields]] = JSON_FIELDS.has(k) ? JSON.stringify(v) : v;
        if ((f.kind ?? before.kind) === 'online') {
          if (f.paperTotal != null) throw new CommandRejection('validation_failed', 'only a paper exam has a typed total');
          set.paper_total = null;
        }
        await ctx.trx.updateTable('exams').set(set).where('id', '=', p.id).execute();
        const after = await this.view(ctx, p.id);
        if (canonicalJson(after) !== canonicalJson(before)) await this.audit(ctx, 'exam.patched', p.id, { before, after });
        // I3: a field that changes the question sets or the roster re-derives every existing result.
        if (RESULT_FIELDS.some((k) => canonicalJson(after[k]) !== canonicalJson(before[k]))) {
          await this.results.recomputeExam(ctx.trx, ctx.tenantId, p.id, { type: 'staff', id: ctx.actor.sub }, 'exam.patch');
        }
        return { entityId: p.id };
      },
    });

    this.commands.register({
      type: 'exam.set_questions',
      permission: Permission.CreateExams,
      schema: setQuestionsSchema,
      apply: async (ctx, p) => {
        const exam = await ctx.trx.selectFrom('exams').select(['status', 'questions_hash', 'essays_hash']).where('id', '=', p.examId).executeTakeFirst();
        if (!exam) throw new CommandRejection('not_found', 'Exam not found');
        if (exam.status === 'deleted') throw new CommandRejection('entity_deleted', 'Exam was deleted');
        if (!EDITABLE.has(exam.status)) throw new CommandRejection('exam_locked', 'Questions cannot change once the exam has started');
        const ids = p.questions.map((q) => q.bankQuestionId);
        const bank = ids.length
          ? await ctx.trx
              .selectFrom('question_bank')
              .select(['id', 'type', 'text', 'text_ar', 'image_id', 'option_count', 'options', 'options_ar', 'options_in_image', 'correct_options', 'accepted_answers', 'explanation', 'explanation_image_id', 'difficulty', 'default_marks'])
              .where('id', 'in', ids)
              .where('deleted_at', 'is', null)
              .execute()
          : [];
        const byId = new Map(bank.map((b) => [b.id, b]));
        const missing = ids.find((id) => !byId.has(id));
        if (missing) throw new CommandRejection('not_found', `Question ${missing} not found`);

        const snapshot: (SnapshotQuestion & { bankQuestionId: string })[] = p.questions.map((q, position) => {
          const b = byId.get(q.bankQuestionId)!;
          const content: ExamQuestionContent = {
            text: b.text,
            textAr: b.text_ar,
            imageId: b.image_id,
            optionCount: b.option_count,
            options: b.options,
            optionsAr: b.options_ar,
            optionsInImage: b.options_in_image,
            explanation: b.explanation,
            explanationImageId: b.explanation_image_id,
          };
          return {
            id: examQuestionId(p.examId, q.bankQuestionId),
            bankQuestionId: q.bankQuestionId,
            position,
            type: b.type,
            isBonus: q.bonus ?? false,
            marks: formatMarks(parseMarks(q.marks ?? b.default_marks)),
            difficulty: b.difficulty,
            content,
            correctOptions: b.correct_options,
            acceptedAnswers: b.accepted_answers,
            cancelled: false,
          };
        });
        const questionsHash = buildExamFile(p.examId, 'questions', snapshot)?.hash ?? null;
        const essaysHash = buildExamFile(p.examId, 'essays', snapshot)?.hash ?? null;
        // Same files: nothing to write (no seq, no audit, times_used unchanged).
        if (questionsHash === exam.questions_hash && essaysHash === exam.essays_hash) return { entityId: p.examId };
        const summary = examSummary(snapshot);
        if (summary.marksPool === null) throw new CommandRejection('validation_failed', 'total marks exceed 9999.99');

        const previous = new Set((await loadSnapshot(ctx.trx, p.examId)).map((q) => q.id));
        await ctx.trx.deleteFrom('exam_questions').where('exam_id', '=', p.examId).execute();
        if (snapshot.length) {
          await ctx.trx
            .insertInto('exam_questions')
            .values(
              snapshot.map((q) => ({
                id: q.id,
                tenant_id: ctx.tenantId,
                exam_id: p.examId,
                bank_question_id: q.bankQuestionId,
                position: q.position,
                type: q.type,
                is_bonus: q.isBonus,
                marks: q.marks,
                difficulty: q.difficulty,
                content: JSON.stringify(q.content),
                correct_options: q.correctOptions == null ? null : JSON.stringify(q.correctOptions),
                accepted_answers: q.acceptedAnswers == null ? null : JSON.stringify(q.acceptedAnswers),
              })),
            )
            .execute();
        }
        await ctx.trx
          .updateTable('exams')
          .set({
            questions_hash: questionsHash,
            essays_hash: essaysHash,
            question_count: summary.questionCount,
            essay_count: summary.essayCount,
            bonus_count: summary.bonusCount,
            marks_pool: summary.marksPool,
          })
          .where('id', '=', p.examId)
          .execute();
        // times_used counts the exams a question was added to (re-saving an exam does not count again).
        const added = snapshot.filter((q) => !previous.has(q.id)).map((q) => q.bankQuestionId);
        if (added.length) {
          await ctx.trx
            .updateTable('question_bank')
            .set((eb) => ({ times_used: eb('times_used', '+', 1) }))
            .where('id', 'in', added)
            .execute();
        }
        await this.audit(ctx, 'exam.questions_set', p.examId, {
          bankQuestionIds: ids,
          examQuestionIds: snapshot.map((q) => q.id),
          questionsHash,
          essaysHash,
          ...summary,
        });
        // I3: results already stored (a ready exam tried on devices) follow the new snapshot. The new
        // snapshot is copied from the bank, so earlier exam.regrade fixes are gone.
        await this.results.recomputeExam(ctx.trx, ctx.tenantId, p.examId, { type: 'staff', id: ctx.actor.sub }, 'exam.set_questions');
        return { entityId: p.examId };
      },
    });

    this.commands.register({
      type: 'exam.set_status',
      permission: Permission.RunExams,
      schema: setStatusSchema,
      apply: async (ctx, p) => {
        const exam = await ctx.trx.selectFrom('exams').select(['status', 'kind', 'question_count', 'paper_total']).where('id', '=', p.examId).executeTakeFirst();
        if (!exam) throw new CommandRejection('not_found', 'Exam not found');
        if (exam.status === 'deleted') throw new CommandRejection('entity_deleted', 'Exam was deleted');
        if (exam.status === p.status) return { entityId: p.examId };
        const allowed =
          TRANSITIONS[exam.status].includes(p.status) ||
          (exam.kind === 'paper' && exam.status === 'ready' && p.status === 'finished') ||
          // Marks written by hand have nothing to prepare or run.
          (marksOnly(exam) && p.status === 'finished');
        if (!allowed) throw new CommandRejection('invalid_transition', `An exam cannot go from ${exam.status} to ${p.status}`);
        await ctx.trx.updateTable('exams').set({ status: p.status }).where('id', '=', p.examId).execute();
        if (exam.status === 'draft' || p.status === 'draft') {
          // R12: draft-time submissions count only while the exam is draft, so crossing that line re-derives every result.
          await this.results.recomputeExam(ctx.trx, ctx.tenantId, p.examId, { type: 'staff', id: ctx.actor.sub }, 'exam.set_status');
        } else {
          // R11: results are family-visible only while the exam is finished (newly shown rows notify, 2d).
          await this.results.refreshVisibility(ctx.trx, ctx.tenantId, p.examId);
        }
        // R13: the feed redacts per-answer correctness unless the exam is finished; re-send every result when that flips.
        if ((exam.status === 'finished') !== (p.status === 'finished')) await touchResults(ctx.trx, p.examId);
        await this.audit(ctx, 'exam.status_changed', p.examId, { from: exam.status, to: p.status });
        return { entityId: p.examId };
      },
    });

    this.commands.register({ type: 'exam.regrade', permission: Permission.CreateExams, schema: regradeSchema, apply: (ctx, p) => this.regrade(ctx, p) });
  }

  /**
   * Fixes a frozen question's answer key or (un)cancels it, in any exam status but deleted. Rebuilds
   * the question/essay file hashes and the summary (T5-m3: the file routes compare against them),
   * re-derives every result and reranks. recompute writes the per-result exam_result.grade_changed
   * audits for family-visible results (R6); this writes one exam.regraded audit. An identical
   * regrade writes nothing.
   */
  private async regrade(ctx: CommandContext, p: RegradePayload) {
    const exam = await ctx.trx.selectFrom('exams').select('status').where('id', '=', p.examId).executeTakeFirst();
    if (!exam) throw new CommandRejection('not_found', 'Exam not found');
    if (exam.status === 'deleted') throw new CommandRejection('entity_deleted', 'Exam was deleted');
    const q = await ctx.trx
      .selectFrom('exam_questions')
      .select(['type', 'content', 'correct_options', 'accepted_answers', 'cancelled'])
      .where('id', '=', p.questionId)
      .where('exam_id', '=', p.examId)
      .executeTakeFirst();
    if (!q) throw new CommandRejection('not_found', 'Question not found');

    let set: { correct_options: string } | { accepted_answers: string } | { cancelled: boolean };
    let same: boolean;
    if (p.action === 'set_key') {
      const problem = keyProblem(q.type, q.content.optionCount ?? null, p);
      if (problem) throw new CommandRejection('validation_failed', problem);
      if (p.correctOptions) {
        same = canonicalJson(p.correctOptions) === canonicalJson(q.correct_options);
        set = { correct_options: JSON.stringify(p.correctOptions) };
      } else {
        same = canonicalJson(p.acceptedAnswers) === canonicalJson(q.accepted_answers);
        set = { accepted_answers: JSON.stringify(p.acceptedAnswers) };
      }
    } else {
      const cancelled = p.action === 'cancel';
      same = q.cancelled === cancelled;
      set = { cancelled };
    }
    // Identical regrade: no hash change, no seq, no audit.
    if (same) return { entityId: p.examId };

    await ctx.trx.updateTable('exam_questions').set(set).where('id', '=', p.questionId).where('exam_id', '=', p.examId).execute();
    await this.refreshFiles(ctx, p.examId);
    const changes = await this.results.recomputeExam(ctx.trx, ctx.tenantId, p.examId, { type: 'staff', id: ctx.actor.sub }, 'exam.regrade');
    await this.audit(ctx, 'exam.regraded', p.examId, { questionId: p.questionId, action: p.action, changes });
    return { entityId: p.examId };
  }

  /** Rewrites the exams row's file hashes and question summary from the current exam_questions. */
  private async refreshFiles(ctx: CommandContext, examId: string): Promise<void> {
    const snapshot = await loadSnapshot(ctx.trx, examId);
    const summary = examSummary(snapshot);
    // A regrade never changes the pool: it counts cancelled questions too (R8), and marks are frozen.
    if (summary.marksPool === null) throw new CommandRejection('validation_failed', 'total marks exceed 9999.99');
    await ctx.trx
      .updateTable('exams')
      .set({
        questions_hash: buildExamFile(examId, 'questions', snapshot)?.hash ?? null,
        essays_hash: buildExamFile(examId, 'essays', snapshot)?.hash ?? null,
        question_count: summary.questionCount,
        essay_count: summary.essayCount,
        bonus_count: summary.bonusCount,
        marks_pool: summary.marksPool,
      })
      .where('id', '=', examId)
      .execute();
  }

  private async assertGroup(ctx: CommandContext, groupId: string): Promise<void> {
    const g = await ctx.trx.selectFrom('groups').select('status').where('id', '=', groupId).executeTakeFirst();
    if (!g || g.status === 'deleted') throw new CommandRejection('not_found', 'Group not found');
  }

  /** Every student id is a live student of the tenant and every grader an active member (else not_found). */
  private async assertReferences(ctx: CommandContext, s: Settings): Promise<void> {
    const students = [
      ...new Set([...(s.participantStudentIds ?? []), ...(s.bonusStudentIds ?? []), ...(s.showWrongAnswersStudentIds ?? []), ...(s.smartStudents ?? []).map((x) => x.studentId)]),
    ];
    if (students.length) {
      const found = await ctx.trx.selectFrom('students').select('id').where('id', 'in', students).where('deleted_at', 'is', null).execute();
      if (found.length !== students.length) throw new CommandRejection('not_found', 'Student not found');
    }
    const staff = (s.essayGraders ?? []).map((g) => g.staffId);
    if (staff.length) {
      const found = await ctx.trx.selectFrom('memberships').select('user_id').where('user_id', 'in', staff).where('status', '=', 'active').execute();
      if (found.length !== staff.length) throw new CommandRejection('not_found', 'Staff member not found');
    }
  }

  private async viewOrNull(ctx: CommandContext, id: string): Promise<ExamView | null> {
    const r = await selectExams(ctx.trx).where('id', '=', id).executeTakeFirst();
    return r ? examView(r) : null;
  }

  private async view(ctx: CommandContext, id: string): Promise<ExamView> {
    return (await this.viewOrNull(ctx, id))!;
  }

  private audit(ctx: CommandContext, action: 'exam.created' | 'exam.patched' | 'exam.questions_set' | 'exam.status_changed' | 'exam.regraded', id: string, data: object) {
    return ctx.audit.record(ctx.trx, { tenantId: ctx.tenantId, actorType: 'staff', actorId: ctx.actor.sub, action, entity: 'exam', entityId: id, data });
  }
}

/** exam.regrade set_key: the key must fit the question type (the bank's rules); essays have no key. */
function keyProblem(type: 'mcq' | 'numeric' | 'essay', optionCount: number | null, p: RegradePayload): string | null {
  if (type === 'essay') return 'an essay has no answer key';
  if (type === 'mcq') {
    const c = p.correctOptions;
    if (!c) return 'an mcq key is correctOptions';
    const n = optionCount ?? 0;
    if (c.length > n) return 'correctOptions must hold 1..optionCount entries';
    if (!distinct(c.map(String))) return 'correctOptions must be distinct';
    if (c.some((i) => i >= n)) return 'correctOptions out of range';
    return null;
  }
  const a = p.acceptedAnswers;
  if (!a) return 'a numeric key is acceptedAnswers';
  if (a.some((x) => normalizeNumeric(x) === null)) return 'acceptedAnswers must be plain numbers or fractions';
  return null;
}
