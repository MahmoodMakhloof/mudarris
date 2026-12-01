import { Body, Controller, Delete, HttpCode, Put, Req, UseGuards } from '@nestjs/common';
import type { AccessClaims } from '../auth/tokens';
import { AuthenticatedOnly } from '../permissions/require-permission.decorator';
import { InboxService } from './inbox.service';
import { StaffNotificationWriteThrottleGuard } from './staff-write.throttle';

/** Staff push-token registration (FCM). Any logged-in staff member; tokens are never logged. */
@Controller('devices')
@AuthenticatedOnly()
@UseGuards(StaffNotificationWriteThrottleGuard)
export class DevicesController {
  constructor(private readonly inbox: InboxService) {}

  @Put('push-token')
  @HttpCode(204)
  async put(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    await this.inbox.setStaffPushToken(req.user, body);
  }

  @Delete('push-token')
  @HttpCode(204)
  async remove(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    await this.inbox.deleteStaffPushToken(req.user, body);
  }
}
