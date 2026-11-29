import { Controller, Delete, Get, HttpCode, Param, Post, Req } from '@nestjs/common';
import type { AccessClaims } from '../auth/tokens';
import { isAccessScope } from '../common/access-scope';
import { apiError } from '../common/api-error';
import { ParseUuidOr404Pipe } from '../common/uuid';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { AccessCodesService } from './access-codes.service';

@Controller('students/:id')
@RequirePermission(Permission.ManageAccessCodes)
export class AccessCodesController {
  constructor(private readonly codes: AccessCodesService) {}

  @Get('access-codes')
  show(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Student')) id: string) {
    return this.codes.show(req.user.tid, id);
  }

  @Post('access-codes/:scope/rotate')
  rotate(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Student')) id: string, @Param('scope') scope: string) {
    if (!isAccessScope(scope)) throw apiError(400, 'validation_failed', 'scope must be parent or student');
    return this.codes.rotate(req.user, id, scope);
  }

  @Get('devices')
  devices(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Student')) id: string) {
    return this.codes.listDevices(req.user.tid, id);
  }

  @Delete('devices/:deviceId')
  @HttpCode(204)
  async revoke(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Student')) id: string, @Param('deviceId', new ParseUuidOr404Pipe('Device')) deviceId: string) {
    await this.codes.revokeDevice(req.user, id, deviceId);
  }
}
