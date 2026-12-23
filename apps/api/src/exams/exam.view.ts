import { type Selectable, sql, type Transaction } from 'kysely';
import type { DB, ExamsTable } from '../db/schema';

/** Every `exams` column except tenant_id (`exam_date` is read as YYYY-MM-DD text via EXAM_DATE). Never exam_questions. */
export const EXAM_COLS = [
  'id', 'group_id', 'kind', 'title', 'subject', 'term', 'duration_minutes', 'shuffle_questions', 'shuffle_options', 'allow_back',
  'questions_per_student', 'essays_per_student', 'participant_student_ids', 'smart_students', 'bonus_student_ids',
  'show_wrong_answers_student_ids', 'essay_graders', 'status', 'questions_hash', 'essays_hash', 'question_count', 'essay_count',
  'bonus_count', 'marks_pool', 'paper_total', 'created_at', 'updated_at',
] as const;

export const EXAM_DATE = sql<string>`to_char(exam_date, 'YYYY-MM-DD')`.as('exam_date');

export type ExamRow = Selectable<Pick<ExamsTable, (typeof EXAM_COLS)[number]>> & { exam_date: string };

/** The exam as the change feed (and audits) carry it: hashes and counts only, never question content or keys. */
export function examView(r: ExamRow) {
  return {
    id: r.id,
    groupId: r.group_id,
    kind: r.kind,
    title: r.title,
    subject: r.subject,
    term: r.term,
    examDate: r.exam_date,
    durationMinutes: r.duration_minutes,
    shuffleQuestions: r.shuffle_questions,
    shuffleOptions: r.shuffle_options,
    allowBack: r.allow_back,
    questionsPerStudent: r.questions_per_student,
    essaysPerStudent: r.essays_per_student,
    participantStudentIds: r.participant_student_ids,
    smartStudents: r.smart_students,
    bonusStudentIds: r.bonus_student_ids,
    showWrongAnswersStudentIds: r.show_wrong_answers_student_ids,
    essayGraders: r.essay_graders,
    status: r.status,
    questionsHash: r.questions_hash,
    essaysHash: r.essays_hash,
    questionCount: r.question_count,
    essayCount: r.essay_count,
    bonusCount: r.bonus_count,
    marksPool: r.marks_pool,
    paperTotal: r.paper_total,
    createdAt: r.created_at.toISOString(),
    updatedAt: r.updated_at.toISOString(),
  };
}
export type ExamView = ReturnType<typeof examView>;

/** A paper exam corrected by hand: no questions here, only each student's mark out of `paper_total`. */
export const marksOnly = (e: { question_count: number; paper_total: string | null }): boolean => e.question_count === 0 && e.paper_total !== null;

/** Exam rows by id (any status; RLS scopes the tenant). */
export function selectExams(trx: Transaction<DB>) {
  return trx.selectFrom('exams').select(EXAM_COLS).select(EXAM_DATE);
}
