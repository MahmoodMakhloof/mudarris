import type { Selectable, Transaction } from 'kysely';
import type { DB, LessonsTable } from '../db/schema';

type LessonRow = Pick<Selectable<LessonsTable>, 'id' | 'subject' | 'stage' | 'grade_year' | 'term' | 'name' | 'sort_order'>;
export const LESSON_COLS = ['id', 'subject', 'stage', 'grade_year', 'term', 'name', 'sort_order'] as const;

/** The lesson as the change feed (and delete audits) carry it. */
export const lessonView = (r: LessonRow) => ({
  id: r.id,
  subject: r.subject,
  stage: r.stage,
  gradeYear: r.grade_year,
  term: r.term,
  name: r.name,
  sortOrder: r.sort_order,
});

/**
 * Resolves a client-sent lesson id to the canonical lesson id (R15): the id itself when
 * a lesson has it, else the lesson it was deduplicated onto by lesson.create, else the
 * id unchanged (the caller then reports not_found). `aliased` is true when resolved
 * through lesson_aliases.
 */
export async function resolveLessonId(trx: Transaction<DB>, id: string): Promise<{ id: string; aliased: boolean }> {
  const own = await trx.selectFrom('lessons').select('id').where('id', '=', id).executeTakeFirst();
  if (own) return { id, aliased: false };
  const alias = await trx.selectFrom('lesson_aliases').select('lesson_id').where('alias_id', '=', id).executeTakeFirst();
  return alias ? { id: alias.lesson_id, aliased: true } : { id, aliased: false };
}
