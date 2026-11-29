import { Injectable, OnModuleInit } from '@nestjs/common';
import { Selectable, sql, Transaction } from 'kysely';
import { z } from 'zod';
import { GRADES, STAGES, TERMS } from '../common/egypt';
import { UUID_RE } from '../common/uuid';
import type { DB, LessonsTable } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';

const uuid = z.string().regex(UUID_RE, 'must be a uuid');
const fields = {
  subject: z.string().trim().min(1).max(100),
  stage: z.enum(STAGES),
  gradeYear: z.enum(GRADES).nullable(),
  term: z.enum(TERMS).nullable(),
  name: z.string().trim().min(1).max(200),
  sortOrder: z.number().int().min(0).max(100000),
};

const gradeOk = (grade: string | null | undefined, stage: string) => !grade || grade.endsWith(`_${stage}`);

const createSchema = z
  .object({ id: uuid, subject: fields.subject, stage: fields.stage, name: fields.name })
  .extend({ gradeYear: fields.gradeYear.optional(), term: fields.term.optional(), sortOrder: fields.sortOrder.optional() })
  .strict()
  .refine((p) => gradeOk(p.gradeYear, p.stage), { message: 'gradeYear does not belong to stage', path: ['gradeYear'] });

const patchSchema = z
  .object({
    id: uuid,
    fields: z
      .object(fields)
      .partial()
      .strict()
      .refine((f) => Object.values(f).some((v) => v !== undefined), 'at least one field is required'),
  })
  .strict();

type LessonRow = Pick<Selectable<LessonsTable>, 'id' | 'subject' | 'stage' | 'grade_year' | 'term' | 'name' | 'sort_order'>;
const COLS = ['id', 'subject', 'stage', 'grade_year', 'term', 'name', 'sort_order'] as const;

const lessonView = (r: LessonRow) => ({
  id: r.id,
  subject: r.subject,
  stage: r.stage,
  gradeYear: r.grade_year,
  term: r.term,
  name: r.name,
  sortOrder: r.sort_order,
});

/** Finds a lesson (other than `exceptId`) with the same natural key (case-insensitive subject/name). */
function findByNaturalKey(
  trx: Transaction<DB>,
  k: { subject: string; stage: string; gradeYear: string | null; term: string | null; name: string },
  exceptId?: string,
) {
  let q = trx
    .selectFrom('lessons')
    .select('id')
    .where(sql<boolean>`lower(subject) = lower(${k.subject})`)
    .where('stage', '=', k.stage as never)
    .where(sql<boolean>`coalesce(grade_year, '') = ${k.gradeYear ?? ''}`)
    .where(sql<boolean>`coalesce(term, '') = ${k.term ?? ''}`)
    .where(sql<boolean>`lower(name) = lower(${k.name})`);
  if (exceptId) q = q.where('id', '<>', exceptId);
  return q.executeTakeFirst();
}

/** lesson.create / lesson.patch + the `lessons` feed entity. (lesson delete lives in entity.delete.) */
@Injectable()
export class LessonCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
  ) {}

  onModuleInit(): void {
    this.feed.register({
      entity: 'lessons',
      permission: Permission.ViewExams,
      load: async (trx, ids) => {
        const rows = await trx.selectFrom('lessons').select(COLS).where('id', 'in', ids).execute();
        return new Map(rows.map((r) => [r.id, lessonView(r)]));
      },
    });

    this.commands.register({
      type: 'lesson.create',
      permission: Permission.CreateExams,
      schema: createSchema,
      apply: async (ctx, p) => {
        const exists = await ctx.trx.selectFrom('lessons').select('id').where('id', '=', p.id).executeTakeFirst();
        if (exists) throw new CommandRejection('already_exists', 'Lesson already exists');
        const key = { subject: p.subject, stage: p.stage, gradeYear: p.gradeYear ?? null, term: p.term ?? null, name: p.name };
        // Same natural key already present: applied, and the client re-keys to the existing id.
        const dup = await findByNaturalKey(ctx.trx, key);
        if (dup) return { entityId: dup.id };
        await ctx.trx
          .insertInto('lessons')
          .values({
            id: p.id,
            tenant_id: ctx.tenantId,
            subject: p.subject,
            stage: p.stage,
            grade_year: key.gradeYear,
            term: key.term,
            name: p.name,
            ...(p.sortOrder !== undefined ? { sort_order: p.sortOrder } : {}),
          })
          .execute();
        return { entityId: p.id };
      },
    });

    this.commands.register({
      type: 'lesson.patch',
      permission: Permission.CreateExams,
      schema: patchSchema,
      apply: async (ctx, p) => {
        const cur = await ctx.trx.selectFrom('lessons').select(COLS).where('id', '=', p.id).executeTakeFirst();
        if (!cur) throw new CommandRejection('not_found', 'Lesson not found');
        const f = p.fields;
        const next = {
          subject: f.subject ?? cur.subject,
          stage: f.stage ?? cur.stage,
          gradeYear: f.gradeYear !== undefined ? f.gradeYear : cur.grade_year,
          term: f.term !== undefined ? f.term : cur.term,
          name: f.name ?? cur.name,
        };
        if (!gradeOk(next.gradeYear, next.stage)) throw new CommandRejection('validation_failed', 'gradeYear does not belong to stage');
        if (await findByNaturalKey(ctx.trx, next, p.id)) throw new CommandRejection('already_exists', 'A lesson with this name already exists');
        await ctx.trx
          .updateTable('lessons')
          .set({
            subject: next.subject,
            stage: next.stage,
            grade_year: next.gradeYear,
            term: next.term,
            name: next.name,
            ...(f.sortOrder !== undefined ? { sort_order: f.sortOrder } : {}),
          })
          .where('id', '=', p.id)
          .execute();
        return { entityId: p.id };
      },
    });
  }
}
