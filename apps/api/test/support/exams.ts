import { randomUUID } from 'node:crypto';
import type { INestApplication } from '@nestjs/common';
import request from 'supertest';
import type { Transaction } from 'kysely';
import type { DB } from '../../src/db/schema';
import type { ExamFamilyReads } from '../../src/exams/exam-family-reads.service';
import { examResultId } from '../../src/exams/exam-ids';
import { cmd, postCommands } from './sync';

export const QUESTION_SCOPE = { subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', term: 'term1' } as const;

/** A bank question spec: anything question.create takes except `id` (filled in) and the defaults below. */
export type QuestionSpec = Record<string, unknown>;

/** A default one-mark MCQ (4 options, key 1). Override any field. */
export const mcqSpec = (over: QuestionSpec = {}): QuestionSpec => ({
  ...QUESTION_SCOPE, type: 'mcq', text: '2+2?', optionCount: 4, options: ['3', '4', '5', '22'], correctOptions: [1], difficulty: 'easy', ...over,
});
export const essaySpec = (over: QuestionSpec = {}): QuestionSpec => ({ ...QUESTION_SCOPE, type: 'essay', text: 'Explain.', difficulty: 'medium', ...over });
export const numericSpec = (over: QuestionSpec = {}): QuestionSpec => ({
  ...QUESTION_SCOPE, type: 'numeric', text: 'Half?', acceptedAnswers: ['1/2'], difficulty: 'hard', ...over,
});

async function applied(app: INestApplication, token: string, type: string, payload: object): Promise<void> {
  const r = (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
  if (r?.status !== 'applied') throw new Error(`${type} failed: ${JSON.stringify(r)}`);
}

/** Creates bank questions from specs (MCQ defaults when a spec is `{}`); returns their ids in order. A spec without `type` is merged over mcqSpec(). */
export async function seedQuestions(app: INestApplication, token: string, specs: QuestionSpec[]): Promise<string[]> {
  const ids: string[] = [];
  for (const s of specs) {
    const id = randomUUID();
    await applied(app, token, 'question.create', { ...(s.type ? {} : mcqSpec()), ...s, id });
    ids.push(id);
  }
  return ids;
}

/** Creates a group (owner-style token) and returns its id. */
export async function seedGroup(app: INestApplication, token: string): Promise<string> {
  const id = randomUUID();
  await applied(app, token, 'group.create', { id, name: 'G', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary' });
  return id;
}

/**
 * exam.create (+ exam.set_questions when `questions` is given). `questions` items are bank ids or
 * `{bankQuestionId, marks?, bonus?}`. Returns the exam id.
 */
export async function seedExam(
  app: INestApplication,
  token: string,
  opts: {
    groupId: string;
    questions?: (string | { bankQuestionId: string; marks?: string; bonus?: boolean })[];
    kind?: 'online' | 'paper';
    title?: string;
    examDate?: string;
    durationMinutes?: number;
    settings?: Record<string, unknown>;
    /** Moves the exam out of draft after its questions are set (draft → ready → running → finished). */
    status?: 'ready' | 'running' | 'finished';
  },
): Promise<string> {
  const id = randomUUID();
  await applied(app, token, 'exam.create', {
    id,
    kind: opts.kind ?? 'online',
    groupId: opts.groupId,
    title: opts.title ?? 'Exam',
    subject: 'Math',
    examDate: opts.examDate ?? '2026-12-10',
    durationMinutes: opts.durationMinutes ?? 30,
    ...(opts.settings ? { settings: opts.settings } : {}),
  });
  if (opts.questions) {
    const questions = opts.questions.map((q) => (typeof q === 'string' ? { bankQuestionId: q } : q));
    await applied(app, token, 'exam.set_questions', { examId: id, questions });
  }
  if (opts.status) {
    const path = ['ready', 'running', 'finished'] as const;
    for (const status of path.slice(0, path.indexOf(opts.status) + 1)) await applied(app, token, 'exam.set_status', { examId: id, status });
  }
  return id;
}

export type FeedChange = { seq: number; entity: string; id: string; op: 'upsert' | 'delete'; data: Record<string, unknown> | null };

/** The whole change feed from 0 for `token` (follows `hasMore`). */
export async function feedAll(app: INestApplication, token: string): Promise<{ changes: FeedChange[]; next: number }> {
  const changes: FeedChange[] = [];
  let after = 0;
  for (;;) {
    const r = await request(app.getHttpServer()).get(`/sync/changes?after=${after}&limit=1000`).set({ Authorization: `Bearer ${token}` });
    if (r.status !== 200) throw new Error(`feed failed: ${r.status} ${JSON.stringify(r.body)}`);
    changes.push(...r.body.changes);
    after = r.body.next;
    if (!r.body.hasMore) return { changes, next: r.body.next };
  }
}

/** The result ids a family sees for the student, read through the family gate (ExamFamilyReads.summaries). */
export async function familyResultIds(reads: ExamFamilyReads, trx: Transaction<DB>, tenantId: string, studentId: string): Promise<string[]> {
  return (await reads.summaries(trx, tenantId, studentId, { limit: 50 })).map((r) => examResultId(r.examId, studentId));
}
