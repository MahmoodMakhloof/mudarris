import { Body, Controller, Post, Req } from '@nestjs/common';
import type { AccessClaims } from '../auth/tokens';
import { AuthenticatedOnly } from '../permissions/require-permission.decorator';
import { CheckoutService } from './checkout.service';

/** Owner-only is enforced in CheckoutService (403 forbidden). */
@Controller('billing')
export class CheckoutController {
  constructor(private readonly checkout: CheckoutService) {}

  @AuthenticatedOnly()
  @Post('checkout')
  start(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    return this.checkout.start(req.user, body as never);
  }
}
