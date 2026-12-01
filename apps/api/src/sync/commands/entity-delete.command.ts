import { Injectable, OnModuleInit } from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import { zUuid } from '../../common/uuid';
import { groupView, GROUP_COLUMNS } from '../../groups/groups.service';
import { LESSON_COLS, lessonView, resolveLessonId } from '../../lessons/lesson.view';
import { loadStudentViews } from '../../students/student.view';
import type { AuditAction } from '../../audit/audit.service';
import { examView, selectExams } from '../../exams/exam.view';
import { refreshFamilyVisibility } from '../../exams/family-visibility';
import { touchResults } from '../../exams/result.view';
import { QUESTION_COLS, questionView } from '../../exams/question.view';
import { Permission } from '../../permissions/permission.enum';
import { CommandRegistry } from './command.registry';
import { type CommandContext, CommandRejection } from './command.types';

/** One deletable entity kind: the permission it needs and how it is removed. */
interface Deleter {
  permission: Permission;
  /** Removes the entity; returns the id actually affected (differs for a lesson alias). Audits carry `before` (spec §4.4). */
  run(ctx: CommandContext, id: string): Promise<string>;
}

const audit = (ctx: CommandContext, action: Extract<AuditAction, 'group.deleted' | 'lesson.deleted' | 'student.deleted' | 'question.deleted' | 'exam.deleted'>, entity: string, id: string, data?: object) =>
  ctx.audit.record(ctx.trx, {
    tenantId: ctx.tenantId,
    actorType: 'staff',
    actorId: ctx.actor.sub,
    action,
    entity,
    entityId: id,
    data,
  });

/** Per-entity deleters. */
const DELETERS: Record<string, Deleter> = {
  group: {
    permission: Permission.EditGroups,
    async run(ctx, id) {
      const g = await ctx.trx.selectFrom('groups').select(GROUP_COLUMNS).where('id', '=', id).executeTakeFirst();
      if (!g) throw new CommandRejection('not_found', 'Group not found');
      if (g.status !== 'deleted') {
        await ctx.trx.updateTable('groups').set({ status: 'deleted' }).where('id', '=', id).execute();
        await audit(ctx, 'group.deleted', 'group', id, { before: groupView(g) });
      }
      return id;
    },
  },
  student: {
    permission: Permission.DeleteStudents,
    async run(ctx, id) {
      const [before] = await loadStudentViews(ctx.trx, [id]);
      if (!before) throw new CommandRejection('not_found', 'Student not found');
      if (before.deletedAt) return id; // already deleted: idempotent
      await ctx.trx.updateTable('students').set({ deleted_at: sql<Date>`now()` }).where('id', '=', id).execute();
      // R11: a deleted student's codes stop working and their family devices are signed out, same transaction.
      const codes = ctx.trx.selectFrom('access_codes').select('id').where('student_id', '=', id).where('active', '=', true);
      await ctx.trx
        .updateTable('family_devices')
        .set({ revoked_at: sql<Date>`now()` })
        .where('access_code_id', 'in', codes)
        .where('revoked_at', 'is', null)
        .execute();
      await ctx.trx.updateTable('access_codes').set({ active: false, rotated_at: sql<Date>`now()` }).where('student_id', '=', id).where('active', '=', true).execute();
      await audit(ctx, 'student.deleted', 'student', id, { before });
      return id;
    },
  },
  lesson: {
    permission: Permission.CreateExams,
    async run(ctx, sentId) {
      // R15: the client may still name the id a deduplicated lesson.create sent.
      const { id } = await resolveLessonId(ctx.trx, sentId);
      const gone = await ctx.trx.deleteFrom('lessons').where('id', '=', id).returning(LESSON_COLS).executeTakeFirst();
      if (!gone) throw new CommandRejection('not_found', 'Lesson not found');
      await audit(ctx, 'lesson.deleted', 'lesson', id, { before: lessonView(gone) });
      return id;
    },
  },
  question: {
    permission: Permission.CreateExams,
    async run(ctx, id) {
      const q = await ctx.trx.selectFrom('question_bank').select(QUESTION_COLS).where('id', '=', id).executeTakeFirst();
      if (!q) throw new CommandRejection('not_found', 'Question not found');
      if (!q.deleted_at) {
        // Soft delete: exam snapshots already hold their own copy of the question.
        await ctx.trx.updateTable('question_bank').set({ deleted_at: sql<Date>`now()` }).where('id', '=', id).execute();
        await audit(ctx, 'question.deleted', 'question', id, { before: questionView(q) });
      }
      return id;
    },
  },
  exam: {
    permission: Permission.CreateExams,
    async run(ctx, id) {
      const e = await selectExams(ctx.trx).where('id', '=', id).executeTakeFirst();
      if (!e) throw new CommandRejection('not_found', 'Exam not found');
      if (e.status !== 'deleted') {
        // Soft delete: results and submissions stay (student work is never dropped).
        await ctx.trx.updateTable('exams').set({ status: 'deleted' }).where('id', '=', id).execute();
        // A deleted exam's results are never family-visible (the shared rule ExamResults.recompute applies);
        // family_visible_at keeps the first-visible time. Grades and ranks are unchanged.
        await refreshFamilyVisibility(ctx.trx, id);
        // R13: a deleted exam's results are redacted in the feed again; re-send them.
        if (e.status === 'finished') await touchResults(ctx.trx, id);
        await audit(ctx, 'exam.deleted', 'exam', id, { before: examView(e) });
      }
      return id;
    },
  },
};

/** Each `entity.delete` kind and the permission it needs (the protocol doc's table is checked against this). */
export const ENTITY_DELETE_PERMISSIONS: Readonly<Record<string, Permission>> = Object.fromEntries(
  Object.entries(DELETERS).map(([entity, d]) => [entity, d.permission]),
);

const schema = z
  .object({
    entity: z.string().refine((e) => Object.hasOwn(DELETERS, e), 'unknown entity'),
    id: zUuid,
  })
  .strict();

/** entity.delete: declares `permission: null` and checks the entity-specific permission itself. */
@Injectable()
export class EntityDeleteCommand implements OnModuleInit {
  constructor(private readonly commands: CommandRegistry) {}

  onModuleInit(): void {
    this.commands.register({
      type: 'entity.delete',
      permission: null,
      schema,
      apply: async (ctx, p) => {
        const d = DELETERS[p.entity];
        if (ctx.actor.role !== 'owner' && !ctx.actor.perms.includes(d.permission)) {
          throw new CommandRejection('forbidden', 'Not allowed');
        }
        return { entityId: await d.run(ctx, p.id) };
      },
    });
  }
}
