import { Controller, Delete, HttpCode, Param, Post, Req } from '@nestjs/common';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { isMediaKind, ProfileMediaService } from './profile-media.service';

/**
 * Teacher page logo and cover. The body is the raw image (`Content-Type: image/png|jpeg|webp`),
 * parsed by the route-specific raw parser in applyBodyParsers (limit MEDIA_BODY_LIMIT, else 413).
 */
@Controller('profile/media')
export class ProfileMediaController {
  constructor(private readonly media: ProfileMediaService) {}

  @Post(':kind')
  @HttpCode(200)
  @RequirePermission(Permission.ManageSettings)
  upload(@Req() req: { user: AccessClaims; body: unknown; headers: Record<string, string | undefined> }, @Param('kind') kind: string) {
    if (!isMediaKind(kind)) throw apiError(404, 'not_found', 'Unknown media kind');
    return this.media.upload(req.user, kind, req.body, req.headers['content-type']);
  }

  @Delete(':kind')
  @HttpCode(204)
  @RequirePermission(Permission.ManageSettings)
  async remove(@Req() req: { user: AccessClaims }, @Param('kind') kind: string): Promise<void> {
    if (!isMediaKind(kind)) throw apiError(404, 'not_found', 'Unknown media kind');
    await this.media.remove(req.user, kind);
  }
}
