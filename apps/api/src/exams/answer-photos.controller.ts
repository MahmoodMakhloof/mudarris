import { Body, Controller, HttpCode, Inject, Param, Post, Req } from '@nestjs/common';
import type { Kysely } from 'kysely';
import { z } from 'zod';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { ParseUuidOr404Pipe, zUuid } from '../common/uuid';
import { parseBody } from '../common/validate';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { RequireAnyPermission } from '../permissions/require-permission.decorator';
import { UPLOAD_LIMITS } from '../storage/object-store';
import { TenantStorage } from '../storage/tenant-storage';
import { withTenant } from '../tenancy/with-tenant';

const uploadBody = z
  .object({
    photos: z
      .array(
        z
          .object({
            studentId: zUuid,
            photoId: zUuid,
            contentType: z.string().max(100),
            bytes: z.number().int().min(1).max(UPLOAD_LIMITS.answerPhoto),
          })
          .strict(),
      )
      .min(1)
      .max(50),
  })
  .strict();
const readBody = z.object({ items: z.array(z.object({ studentId: zUuid, photoId: zUuid }).strict()).min(1).max(200) }).strict();

const notFound = () => apiError(404, 'not_found', 'Not found');

/**
 * Students' answer photos (t/<tenant>/exams/<examId>/answers/<studentId>/<photoId>), only via
 * short-lived signed URLs. An unknown or other-tenant exam or student is 404 not_found. Soft-deleted
 * exams and students are accepted: student work is never refused.
 */
@Controller('exams/:id/answer-photos')
export class AnswerPhotosController {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly storage: TenantStorage,
  ) {}

  @Post('upload-urls')
  @HttpCode(200)
  @RequireAnyPermission(Permission.RunExams, Permission.GradeExams)
  async upload(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Exam')) id: string, @Body() body: unknown) {
    const { photos } = parseBody(uploadBody, body);
    const tid = req.user.tid;
    const examId = id.toLowerCase();
    const studentIds = [...new Set(photos.map((p) => p.studentId))];
    await withTenant(this.db, tid, async (trx) => {
      const exam = await trx.selectFrom('exams').select('id').where('id', '=', examId).executeTakeFirst();
      if (!exam) throw notFound();
      const found = await trx.selectFrom('students').select('id').where('id', 'in', studentIds).execute();
      if (found.length !== studentIds.length) throw notFound();
    });
    return {
      items: await Promise.all(
        photos.map(async (p) => ({
          studentId: p.studentId,
          photoId: p.photoId,
          ...(await this.storage.putUrl(tid, this.storage.answerPhotoKey(tid, examId, p.studentId, p.photoId), p.contentType, p.bytes, UPLOAD_LIMITS.answerPhoto)),
        })),
      ),
    };
  }

  /** Read URLs only for photo ids in that student's result answers[].photoIds; the rest are listed in `unknown`. */
  @Post('read-urls')
  @HttpCode(200)
  @RequireAnyPermission(Permission.GradeExams, Permission.ViewResults)
  async read(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Exam')) id: string, @Body() body: unknown) {
    const { items } = parseBody(readBody, body);
    const tid = req.user.tid;
    const examId = id.toLowerCase();
    const studentIds = [...new Set(items.map((i) => i.studentId))];
    const known = await withTenant(this.db, tid, async (trx) => {
      const exam = await trx.selectFrom('exams').select('id').where('id', '=', examId).executeTakeFirst();
      if (!exam) throw notFound();
      const rows = await trx.selectFrom('exam_results').select(['student_id', 'answers']).where('exam_id', '=', examId).where('student_id', 'in', studentIds).execute();
      return new Set(rows.flatMap((r) => r.answers.flatMap((a) => (a.photoIds ?? []).map((photoId) => `${r.student_id}/${photoId}`))));
    });
    const isKnown = (i: { studentId: string; photoId: string }) => known.has(`${i.studentId}/${i.photoId}`);
    return {
      items: await Promise.all(
        items.filter(isKnown).map(async (i) => ({
          studentId: i.studentId,
          photoId: i.photoId,
          ...(await this.storage.getUrl(tid, this.storage.answerPhotoKey(tid, examId, i.studentId, i.photoId))),
        })),
      ),
      unknown: items.filter((i) => !isKnown(i)),
    };
  }
}
