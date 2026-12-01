import { Injectable } from '@nestjs/common';
import type { Transaction } from 'kysely';
import { apiError } from '../common/api-error';
import type { DB } from '../db/schema';
import { TenantStorage } from '../storage/tenant-storage';
import { type ResultView, resultView, selectResults } from './result.view';

/**
 * THE single family gate over exam results (Phase 2e routes must call this and never read
 * exam_results around it). Only `family_visible` rows exist for a family; that flag is derived by
 * isFamilyVisible (src/exams/family-visibility.ts): final status, no essay pending (approval
 * gating), exam neither draft nor deleted, totalMarks > 0.
 */
@Injectable()
export class ExamFamilyReads {
  constructor(private readonly storage: TenantStorage) {}

  /** The student's family-visible results, newest submission first. */
  async resultsForStudent(trx: Transaction<DB>, tenantId: string, studentId: string): Promise<ResultView[]> {
    const rows = await selectResults(trx)
      .where('tenant_id', '=', tenantId)
      .where('student_id', '=', studentId)
      .where('family_visible', '=', true)
      .orderBy('submitted_at', (ob) => ob.desc().nullsLast())
      .orderBy('id')
      .execute();
    return rows.map(resultView);
  }

  /** Signed read URLs of the student's answer photos for one exam; 404 not_found unless the result is family-visible. */
  async answerPhotoUrls(
    trx: Transaction<DB>,
    tenantId: string,
    studentId: string,
    examId: string,
    audience: 'family',
  ): Promise<{ questionId: string; photoId: string; url: string; expiresAt: string }[]> {
    void audience;
    const r = await trx
      .selectFrom('exam_results')
      .select(['answers', 'family_visible'])
      .where('tenant_id', '=', tenantId)
      .where('exam_id', '=', examId)
      .where('student_id', '=', studentId)
      .executeTakeFirst();
    if (!r || !r.family_visible) throw apiError(404, 'not_found', 'Result not found');
    const photos = r.answers.flatMap((a) => (a.photoIds ?? []).map((photoId) => ({ questionId: a.questionId, photoId })));
    return Promise.all(
      photos.map(async (p) => ({ ...p, ...(await this.storage.getUrl(tenantId, this.storage.answerPhotoKey(tenantId, examId, studentId, p.photoId))) })),
    );
  }
}
