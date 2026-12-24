import { Body, Controller, HttpCode, Post, UseGuards } from '@nestjs/common';
import { z } from 'zod';
import { parseBody } from '../common/validate';
import { newPasswordRule } from './auth.controller';
import { PasswordResetConfirmThrottleGuard, PasswordResetRequestThrottleGuard } from './password-reset-throttle.guard';
import { PasswordResetService } from './password-reset.service';
import { Public } from './public.decorator';

const confirmSchema = z.object({ token: z.string().min(1).max(200), newPassword: newPasswordRule });

@Controller('auth/password-reset')
export class PasswordResetController {
  constructor(private readonly reset: PasswordResetService) {}

  /**
   * Always 202, and the same for unknown, disabled, real and malformed emails (no enumeration): {"status":"sent"}, or
   * {"status":"email_off"} while this server sends no mail to anybody. Then the platform admin gives the link by hand.
   */
  @Public()
  @Post('request')
  @HttpCode(202)
  @UseGuards(PasswordResetRequestThrottleGuard)
  async request(@Body() body: unknown) {
    await this.reset.request(body);
    return { status: this.reset.mailsLinks ? 'sent' : 'email_off' };
  }

  @Public()
  @Post('confirm')
  @HttpCode(204)
  @UseGuards(PasswordResetConfirmThrottleGuard)
  async confirm(@Body() body: unknown) {
    const b = parseBody(confirmSchema, body);
    await this.reset.confirm(b.token, b.newPassword);
  }
}
