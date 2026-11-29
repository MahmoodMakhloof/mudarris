import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql, Transaction } from 'kysely';
import { z } from 'zod';
import { GRADES, STAGES, TERMS } from '../common/egypt';
import { zUuid } from '../common/uuid';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';
import { LESSON_COLS as COLS, lessonView, resolveLessonId } from './lesson.view';

const uuid = zUuid;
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
        // Already deduplicated earlier (another command with the same client id): same answer.
        const known = await resolveLessonId(ctx.trx, p.id);
        if (known.aliased) return { entityId: known.id, data: { canonicalId: known.id } };
        const key = { subject: p.subject, stage: p.stage, gradeYear: p.gradeYear ?? null, term: p.term ?? null, name: p.name };
        // Same natural key already present (R15): record the client's id as an alias so its
        // later patch/delete commands still land, and tell the client to re-key.
        const dup = await findByNaturalKey(ctx.trx, key);
        if (dup) {
          await ctx.trx.insertInto('lesson_aliases').values({ tenant_id: ctx.tenantId, alias_id: p.id, lesson_id: dup.id }).execute();
          return { entityId: dup.id, data: { canonicalId: dup.id } };
        }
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
        const target = await resolveLessonId(ctx.trx, p.id);
        const cur = await ctx.trx.selectFrom('lessons').select(COLS).where('id', '=', target.id).executeTakeFirst();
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
        if (await findByNaturalKey(ctx.trx, next, cur.id)) throw new CommandRejection('already_exists', 'A lesson with this name already exists');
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
          .where('id', '=', cur.id)
          .execute();
        return target.aliased ? { entityId: cur.id, data: { canonicalId: cur.id } } : { entityId: cur.id };
      },
    });
  }
}
