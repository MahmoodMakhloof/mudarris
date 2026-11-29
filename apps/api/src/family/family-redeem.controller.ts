import { Body, Controller, HttpCode, Post, UseGuards } from '@nestjs/common';
import { z } from 'zod';
import { Public } from '../auth/public.decorator';
import { parseBody } from '../common/validate';
import { FamilyService } from './family.service';
import { RedeemThrottleGuard } from './redeem-throttle.guard';

const deviceName = z.string().trim().min(1).max(100).optional();

/** The only unauthenticated Family route; kept apart so FamilyController can require a device token class-wide. */
@Controller('family')
export class FamilyRedeemController {
  constructor(private readonly family: FamilyService) {}

  @Post('redeem')
  @Public()
  @HttpCode(200)
  @UseGuards(RedeemThrottleGuard)
  redeem(@Body() body: { code?: unknown; deviceName?: unknown } | undefined) {
    // A bad code is always 404 invalid_code, whatever its shape.
    const name = parseBody(z.object({ deviceName }).passthrough(), { deviceName: body?.deviceName ?? undefined }).deviceName;
    return this.family.redeem(body?.code, name ?? null);
  }
}
