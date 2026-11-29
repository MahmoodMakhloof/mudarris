import { Controller, Get, Req } from '@nestjs/common';
import type { AccessClaims } from '../auth/tokens';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { GroupsService } from './groups.service';

@Controller('groups')
export class GroupsController {
  constructor(private readonly groups: GroupsService) {}

  @Get()
  @RequirePermission(Permission.ViewGroups)
  list(@Req() req: { user: AccessClaims }) {
    return this.groups.list(req.user.tid);
  }
}
