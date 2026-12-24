import { Controller, Get, Query, Req } from '@nestjs/common';
import type { AccessClaims } from '../auth/tokens';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { ActivityService } from './activity.service';

/** Who did what in this account: for the owner, and for whoever manages the assistants. */
@Controller('activity')
export class ActivityController {
  constructor(private readonly activity: ActivityService) {}

  @Get()
  @RequirePermission(Permission.ManageEmployees)
  list(@Req() req: { user: AccessClaims }, @Query() query: unknown) {
    return this.activity.list(req.user, query);
  }
}
