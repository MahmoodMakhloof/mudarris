import { Body, Controller, Get, HttpCode, Param, Post, Query, Req } from '@nestjs/common';
import { z } from 'zod';
import type { AccessClaims } from '../auth/tokens';
import { parseBody } from '../common/validate';
import { ParseUuidOr404Pipe, zUuid } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { RequireAnyPermission } from '../permissions/require-permission.decorator';
import { ExamFilesService } from './exam-files.service';

const imageBody = z.object({ imageIds: z.array(zUuid).min(1).max(300) }).strict();
const setQuery = z.enum(['questions', 'essays']);

/**
 * Exam question files and their images, only via short-lived signed URLs. An unknown or
 * other-tenant exam is 404 not_found, byte-identical to a random uuid. The per-set audience
 * (grade_exams alone: essays only, once finished) is enforced in ExamFilesService.
 */
@Controller('exams/:id')
export class ExamFilesController {
  constructor(private readonly files: ExamFilesService) {}

  @Get('questions-url')
  @RequireAnyPermission(Permission.RunExams, Permission.CreateExams)
  questions(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Exam')) id: string) {
    return this.files.signedFile(req.user, id.toLowerCase(), 'questions');
  }

  @Get('essays-url')
  @RequireAnyPermission(Permission.GradeExams, Permission.RunExams, Permission.CreateExams)
  essays(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Exam')) id: string) {
    return this.files.signedFile(req.user, id.toLowerCase(), 'essays');
  }

  @Post('image-urls')
  @HttpCode(200)
  @RequireAnyPermission(Permission.GradeExams, Permission.RunExams, Permission.CreateExams)
  images(
    @Req() req: { user: AccessClaims },
    @Param('id', new ParseUuidOr404Pipe('Exam')) id: string,
    @Query('set') set: unknown,
    @Body() body: unknown,
  ) {
    const which = parseBody(setQuery, set);
    const { imageIds } = parseBody(imageBody, body);
    return this.files.imageUrls(req.user, id.toLowerCase(), which, imageIds);
  }
}
