import { Body, Controller, Get, Header, HttpCode, Post, Query, Req, UseGuards, UseInterceptors } from '@nestjs/common';
import { SkipThrottle } from '@nestjs/throttler';
import { z } from 'zod';
import { Public } from '../auth/public.decorator';
import { parseBody } from '../common/validate';
import { guardianName } from '../consent/guardian-name';
import { FamilyAuthenticated } from './family-auth.decorator';
import type { FamilyContext } from './family-auth.guard';
import { FamilyEtagInterceptor } from './family-etag.interceptor';
import { FamilyReadThrottleGuard } from './family-read.throttle';
import { FamilyWelcomeService } from './family-welcome.service';
import { FamilyWriteThrottleGuard } from './family-write.throttle';
import { RedeemThrottleGuard } from './redeem-throttle.guard';

const answer = { version: z.number().int().min(1), guardianName };
const appBody = z.object(answer).strict();
const linkBody = z.object({ code: z.unknown(), ...answer }).strict();

/** The guardian's consent in the family app: what he is asked, and his yes. A student's key is asked nothing. */
@Controller('family')
@UseGuards(FamilyReadThrottleGuard)
@SkipThrottle()
@FamilyAuthenticated()
export class FamilyConsentController {
  constructor(private readonly welcome: FamilyWelcomeService) {}

  @Get('consent')
  @UseInterceptors(FamilyEtagInterceptor)
  show(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    parseBody(z.object({}).strict(), query);
    return this.welcome.consentOf(req.family);
  }

  @Post('consent')
  @HttpCode(200)
  @UseGuards(FamilyWriteThrottleGuard)
  give(@Req() req: { family: FamilyContext }, @Body() body: unknown) {
    return this.welcome.giveInApp(req.family, parseBody(appBody, body));
  }
}

/**
 * The page behind the link a teacher sends a parent (mudarris.online/parent#<code>): whose code it is, the consent when it is
 * asked for, and the app. The code is in the body and never in an address, and it opens no device. A wrong code is the
 * same 404 as at /family/redeem, with the same limit on tries.
 */
@Controller('public/family')
@Public()
@UseGuards(RedeemThrottleGuard)
export class FamilyWelcomeController {
  constructor(private readonly welcome: FamilyWelcomeService) {}

  @Post('welcome')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  show(@Body() body: { code?: unknown } | undefined) {
    return this.welcome.byCode(body?.code);
  }

  @Post('consent')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  give(@Body() body: unknown) {
    const { code, ...b } = parseBody(linkBody, body);
    return this.welcome.giveByLink(code, b);
  }
}
