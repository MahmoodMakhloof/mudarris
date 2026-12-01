import { Controller, Get, Header, HttpCode, Post, Req } from '@nestjs/common';
import type { AccessClaims } from '../auth/tokens';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { type LanSecretRotateView, LanSecretService, type LanSecretView } from './lan-secret.service';

/** The tenant's LAN exam HMAC secret: read by exam runners, rotated by settings managers (secrets in the rotate response only with run_exams or as owner, R10). Never cached. */
@Controller('exams/lan-secret')
export class LanSecretController {
  constructor(private readonly secrets: LanSecretService) {}

  @Get()
  @RequirePermission(Permission.RunExams)
  @Header('Cache-Control', 'no-store')
  show(@Req() req: { user: AccessClaims }): Promise<LanSecretView> {
    return this.secrets.forTenant(req.user.tid);
  }

  @Post('rotate')
  @HttpCode(200)
  @RequirePermission(Permission.ManageSettings)
  @Header('Cache-Control', 'no-store')
  rotate(@Req() req: { user: AccessClaims }): Promise<LanSecretRotateView> {
    return this.secrets.rotate(req.user);
  }
}
