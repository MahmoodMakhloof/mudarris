import { Body, Controller, Delete, HttpCode, Post, Put, Req, UseGuards } from '@nestjs/common';
import { SkipThrottle } from '@nestjs/throttler';
import { InboxService } from '../notifications/inbox.service';
import { FamilyAuthenticated } from './family-auth.decorator';
import type { FamilyContext } from './family-auth.guard';
import { FamilyReadThrottleGuard } from './family-read.throttle';
import { FamilyWriteThrottleGuard } from './family-write.throttle';

/**
 * Family-device writes: its own push token, mute preferences and seen mark. Same auth and shared 120/min
 * device budget as FamilyController, plus 30 writes/min per device. No ETag interceptor (204/200 writes).
 */
// Decorators apply bottom-up: @FamilyAuthenticated (auth guard) is registered before the throttle guards.
@Controller('family')
@UseGuards(FamilyReadThrottleGuard, FamilyWriteThrottleGuard)
@SkipThrottle()
@FamilyAuthenticated()
export class FamilyNotificationsController {
  constructor(private readonly inbox: InboxService) {}

  @Put('push-token')
  @HttpCode(204)
  async setPushToken(@Req() req: { family: FamilyContext }, @Body() body: unknown) {
    await this.inbox.familySetPushToken(req.family, body);
  }

  @Delete('push-token')
  @HttpCode(204)
  async clearPushToken(@Req() req: { family: FamilyContext }) {
    await this.inbox.familyClearPushToken(req.family);
  }

  @Put('notification-preferences')
  @HttpCode(200)
  setPreferences(@Req() req: { family: FamilyContext }, @Body() body: unknown) {
    return this.inbox.setFamilyPreferences(req.family, body);
  }

  @Post('notifications/seen')
  @HttpCode(204)
  async seen(@Req() req: { family: FamilyContext }, @Body() body: unknown) {
    await this.inbox.familySeen(req.family, body);
  }
}
