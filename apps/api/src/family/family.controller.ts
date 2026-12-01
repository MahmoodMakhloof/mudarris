import { Controller, Get, Req, UseGuards, UseInterceptors } from '@nestjs/common';
import { SkipThrottle } from '@nestjs/throttler';
import { FamilyAuthenticated } from './family-auth.decorator';
import type { FamilyContext } from './family-auth.guard';
import { FamilyEtagInterceptor } from './family-etag.interceptor';
import { FamilyReadThrottleGuard } from './family-read.throttle';
import { FamilyService } from './family.service';

/** Every route here requires a family device token (class-level guard); add new Family-data routes here. */
// Decorators apply bottom-up: @FamilyAuthenticated (auth guard) is registered before the per-device throttle guard.
@Controller('family')
@UseInterceptors(FamilyEtagInterceptor)
@UseGuards(FamilyReadThrottleGuard)
@SkipThrottle()
@FamilyAuthenticated()
export class FamilyController {
  constructor(private readonly family: FamilyService) {}

  @Get('me')
  me(@Req() req: { family: FamilyContext }) {
    return this.family.me(req.family);
  }
}
