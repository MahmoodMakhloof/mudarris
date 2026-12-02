import { Inject, Injectable, Logger, OnModuleInit } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { CLOCK, type Clock } from '../common/clock';
import type { DB } from '../db/schema';
import { ExamResults, type ExamResultVisibleChange } from '../exams/exam-results.service';
import { copy } from './copy';
import { guardNotification } from './notification.hooks';
import { NotificationService } from './notification.service';

/**
 * exam_result notifications (C2, C13): one ExamResults.onVisibleChange listener, inside the command
 * transaction. Announces a result only when its family-visible effectiveScore/totalMarks differs from
 * the last announced one (`exam_result|<resultId>|<n>`), so re-showing the same grade and rank-only
 * changes stay silent and A → B → A announces three times. Marks are not money: audience `both`.
 */
@Injectable()
export class ExamResultNotifier implements OnModuleInit {
  private readonly logger = new Logger(ExamResultNotifier.name);

  constructor(
    private readonly results: ExamResults,
    private readonly notifications: NotificationService,
    @Inject(CLOCK) private readonly clock: Clock,
  ) {}

  onModuleInit(): void {
    this.results.onVisibleChange((trx, tenantId, e) =>
      guardNotification(trx, this.logger, 'notify_exam', `exam_result ${e.resultId} ${e.change} (tenant ${tenantId})`, () => this.notify(trx, tenantId, e)),
    );
  }

  private async notify(trx: Transaction<DB>, tenantId: string, e: ExamResultVisibleChange): Promise<void> {
    const student = await trx.selectFrom('students').select(['name', 'deleted_at']).where('id', '=', e.studentId).executeTakeFirst();
    if (!student || student.deleted_at !== null) return;

    // The exam_results row lock (recompute's FOR UPDATE / refreshFamilyVisibility's UPDATE) serialises writers.
    const last = await trx
      .selectFrom('notifications')
      .select(['data', sql<number>`split_part(dedupe_key, '|', 3)::int`.as('n')])
      // recipient/tenant/student narrow to notifications_family_idx; the LIKE then filters a handful of rows.
      .where('recipient', '=', 'family')
      .where('tenant_id', '=', tenantId)
      .where('student_id', '=', e.studentId)
      .where('kind', '=', 'exam_result')
      .where('dedupe_key', 'like', `exam_result|${e.resultId}|%`)
      .orderBy('n', 'desc')
      .limit(1)
      .executeTakeFirst();
    const score = e.after.effectiveScore;
    const total = e.after.totalMarks;
    if (last && last.data.score === score && last.data.total === total) return;

    const exam = await trx.selectFrom('exams').select('title').where('id', '=', e.examId).executeTakeFirstOrThrow();
    const voice = await this.notifications.voice(trx);
    const n = (last?.n ?? 0) + 1;
    const written = await this.notifications.enqueue(
      trx,
      tenantId,
      {
        recipient: 'family',
        kind: 'exam_result',
        studentId: e.studentId,
        audience: 'both',
        rendered: copy.examResult(voice, { student: student.name, examTitle: exam.title, score, total, change: e.change }),
        data: { studentId: e.studentId, examId: e.examId, resultId: e.resultId, score, total },
        dedupeKey: `exam_result|${e.resultId}|${n}`,
      },
      new Date(this.clock()),
      voice,
    );
    // The row lock serialises announcers, so a dedupe hit here means the counter and the rows disagree.
    if (written === null) this.logger.warn(`exam_result ${e.resultId} (tenant ${tenantId}): announcement n=${n} already exists; nothing written`);
  }
}
