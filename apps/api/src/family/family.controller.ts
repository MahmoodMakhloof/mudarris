import { Body, Controller, Get, HttpCode, Post, Req, UseGuards } from '@nestjs/common';
import { z } from 'zod';
import { Public } from '../auth/public.decorator';
import { parseBody } from '../common/validate';
import { FamilyAuthGuard, FamilyContext } from './family-auth.guard';
import { FamilyService } from './family.service';
import { RedeemThrottleGuard } from './redeem-throttle.guard';

const deviceName = z.string().trim().min(1).max(100).optional();

@Controller('family')
@Public() // bypasses the staff guards; family routes authenticate via FamilyAuthGuard
export class FamilyController {
  constructor(private readonly family: FamilyService) {}

  @Post('redeem')
  @HttpCode(200)
  @UseGuards(RedeemThrottleGuard)
  redeem(@Body() body: { code?: unknown; deviceName?: unknown } | undefined) {
    // A bad code is always 404 invalid_code, whatever its shape.
    const name = parseBody(z.object({ deviceName }).passthrough(), { deviceName: body?.deviceName ?? undefined }).deviceName;
    return this.family.redeem(body?.code, name ?? null);
  }

  @Get('me')
  @UseGuards(FamilyAuthGuard)
  me(@Req() req: { family: FamilyContext }) {
    return this.family.me(req.family);
  }
}
