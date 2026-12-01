import type { Selectable } from 'kysely';
import type { QuestionBankTable } from '../db/schema';

type QuestionRow = Selectable<QuestionBankTable>;

export const QUESTION_COLS = [
  'id', 'subject', 'stage', 'grade_year', 'term', 'lesson_id', 'type', 'text', 'text_ar', 'image_id', 'option_count',
  'options', 'options_ar', 'options_in_image', 'correct_options', 'accepted_answers', 'explanation', 'explanation_image_id',
  'difficulty', 'tags', 'default_marks', 'times_used', 'deleted_at', 'updated_at',
] as const;

/** A bank question as the change feed (and audits) carry it. Includes the answer key: the feed is create_exams only. */
export const questionView = (r: Pick<QuestionRow, (typeof QUESTION_COLS)[number]>) => ({
  id: r.id,
  subject: r.subject,
  stage: r.stage,
  gradeYear: r.grade_year,
  term: r.term,
  lessonId: r.lesson_id,
  type: r.type,
  text: r.text,
  textAr: r.text_ar,
  imageId: r.image_id,
  optionCount: r.option_count,
  options: r.options,
  optionsAr: r.options_ar,
  optionsInImage: r.options_in_image,
  correctOptions: r.correct_options,
  acceptedAnswers: r.accepted_answers,
  explanation: r.explanation,
  explanationImageId: r.explanation_image_id,
  difficulty: r.difficulty,
  tags: r.tags,
  defaultMarks: r.default_marks,
  timesUsed: r.times_used,
  deletedAt: r.deleted_at ? r.deleted_at.toISOString() : null,
  updatedAt: r.updated_at.toISOString(),
});
export type QuestionView = ReturnType<typeof questionView>;
