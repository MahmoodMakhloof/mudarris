import { Body, Controller, Get, HttpCode, Post, Query, Req, UseGuards } from '@nestjs/common';
import type { AccessClaims } from '../auth/tokens';
import { AuthenticatedOnly } from '../permissions/require-permission.decorator';
import { InboxService } from './inbox.service';
import { StaffNotificationWriteThrottleGuard } from './staff-write.throttle';

/** The staff alerts bell: owner sees every staff alert, others the kinds whose permission they hold. */
@Controller('alerts')
@AuthenticatedOnly()
export class StaffAlertsController {
  constructor(private readonly inbox: InboxService) {}

  @Get()
  list(@Req() req: { user: AccessClaims }, @Query() query: unknown) {
    return this.inbox.alerts(req.user, query);
  }

  @Post('seen')
  @HttpCode(204)
  @UseGuards(StaffNotificationWriteThrottleGuard)
  async seen(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    await this.inbox.alertsSeen(req.user, body);
  }
}
