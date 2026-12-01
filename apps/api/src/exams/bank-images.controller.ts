import { Body, Controller, HttpCode, Post, Req } from '@nestjs/common';
import { z } from 'zod';
import type { AccessClaims } from '../auth/tokens';
import { parseBody } from '../common/validate';
import { zUuid } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { UPLOAD_LIMITS } from '../storage/object-store';
import { TenantStorage } from '../storage/tenant-storage';

const uploadBody = z
  .object({
    items: z
      .array(z.object({ imageId: zUuid, contentType: z.string().max(100), bytes: z.number().int().min(1).max(UPLOAD_LIMITS.bankImage) }).strict())
      .min(1)
      .max(50),
  })
  .strict();
const readBody = z.object({ imageIds: z.array(zUuid).min(1).max(300) }).strict();

/** Signed URLs for question-bank images (stored at t/<tenant>/qbank/<imageId>). Read URLs are not checked against storage: one may 404 if the image was never uploaded. */
@Controller('question-bank')
@RequirePermission(Permission.CreateExams)
export class BankImagesController {
  constructor(private readonly storage: TenantStorage) {}

  @Post('image-upload-urls')
  @HttpCode(200)
  async upload(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    const { items } = parseBody(uploadBody, body);
    const tid = req.user.tid;
    return {
      items: await Promise.all(
        items.map(async (i) => ({
          imageId: i.imageId,
          ...(await this.storage.putUrl(tid, this.storage.bankImageKey(tid, i.imageId), i.contentType, i.bytes, UPLOAD_LIMITS.bankImage)),
        })),
      ),
    };
  }

  @Post('image-read-urls')
  @HttpCode(200)
  async read(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    const { imageIds } = parseBody(readBody, body);
    const tid = req.user.tid;
    return {
      items: await Promise.all(imageIds.map(async (imageId) => ({ imageId, ...(await this.storage.getUrl(tid, this.storage.bankImageKey(tid, imageId))) }))),
    };
  }
}
