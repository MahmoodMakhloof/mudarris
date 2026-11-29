import { Body, Controller, Get, HttpCode, Param, Post, Req } from '@nestjs/common';
import { Public } from '../auth/public.decorator';
import { RegistrationsService } from './registrations.service';

/** Unauthenticated registration form of a teacher's public page (mudarris.online/<slug>). */
@Controller('public/t/:slug')
export class PublicRegistrationController {
  constructor(private readonly registrations: RegistrationsService) {}

  @Public()
  @Get('registration-form')
  form(@Param('slug') slug: string) {
    return this.registrations.form(slug);
  }

  @Public()
  @Post('registrations')
  @HttpCode(202)
  submit(@Param('slug') slug: string, @Body() body: unknown, @Req() req: { ip?: string }) {
    return this.registrations.submit(slug, body, req.ip ?? 'unknown');
  }
}
