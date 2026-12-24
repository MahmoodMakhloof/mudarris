import { Body, Controller, Get, HttpCode, Post, Req, UseGuards } from '@nestjs/common';
import { z } from 'zod';
import { canonicalEgyptPhone } from '../common/egypt';
import { stripBidiControls } from '../common/text';
import { parseBody } from '../common/validate';
import { slugRule } from '../settings/profile.service';
import { HONORIFICS } from '../settings/teacher-name';
import { AuthService } from './auth.service';
import { AuthenticatedOnly } from '../permissions/require-permission.decorator';
import { AllowMustChangePassword } from './jwt.guard';
import { Public } from './public.decorator';
import { ChangePasswordThrottleGuard } from './change-password-throttle.guard';
import { LoginThrottleGuard } from './login-throttle.guard';
import { SignupThrottleGuard } from './signup-throttle.guard';
import type { AccessClaims } from './tokens';

const email = z.string().trim().toLowerCase().pipe(z.email());
const name = z.string().overwrite(stripBidiControls).trim().min(1).max(200);
const deviceName = z.string().trim().max(200).optional();
/** The rule for every new password (change-password and password reset). */
export const newPasswordRule = z.string().min(8).max(200);

export const signupSchema = z.object({
  email,
  password: z.string().min(8).max(200),
  displayName: name,
  teacherName: name,
  ref: z.string().trim().min(1).max(40).optional(),
  /** Terms acceptance is a sign-up rule: only the literal true passes. */
  acceptTerms: z.literal(true),
  /** Optional page address, same rule as PUT /profile/slug. */
  slug: slugRule.optional(),
  /** Optional title, chosen on the form. It wins over a title typed into teacherName; the gender follows it. */
  honorific: z.enum(HONORIFICS).optional(),
  /** His own WhatsApp number, for whoever runs the platform and never for his page (0053). Empty means none. */
  phone: z
    .string()
    .max(40)
    .nullish()
    .transform((v, ctx) => {
      if (v == null || v.trim() === '') return null;
      const p = canonicalEgyptPhone(v);
      if (p === null) ctx.addIssue({ code: 'custom', message: 'must be an Egyptian mobile number' });
      return p;
    }),
});
/** Web signup adds the Turnstile token (required and verified only when TURNSTILE_ENABLED). The in-app route has none. */
export const webSignupSchema = signupSchema.extend({ turnstileToken: z.string().max(4096).optional() });
export const loginSchema = z.object({ email, password: z.string().min(1).max(200), deviceName });
const tokenSchema = z.object({ refreshToken: z.string().min(1).max(200) });
/** Logout may also name this device's FCM token, so the signed-out phone stops getting staff pushes. */
const logoutSchema = tokenSchema.extend({ pushToken: z.string().min(1).max(4096).optional() });
const changePasswordSchema = z.object({
  currentPassword: z.string().min(1).max(200),
  newPassword: newPasswordRule,
  refreshToken: z.string().min(1).max(200),
});

@Controller('auth')
export class AuthController {
  constructor(private readonly auth: AuthService) {}

  @Public()
  @Post('signup')
  @UseGuards(SignupThrottleGuard)
  signup(@Body() body: unknown) {
    // In-app signup: no Turnstile (Ruling P5-SIGNUP); SignupThrottleGuard is its abuse limit.
    const b = parseBody(signupSchema, body);
    return this.auth.signup({
      email: b.email,
      password: b.password,
      displayName: b.displayName,
      teacherName: b.teacherName,
      honorific: b.honorific,
      phone: b.phone,
      slug: b.slug,
      ref: b.ref,
    });
  }

  @Public()
  @Post('login')
  @HttpCode(200)
  @UseGuards(LoginThrottleGuard)
  login(@Body() body: unknown) {
    const b = parseBody(loginSchema, body);
    return this.auth.login(b.email, b.password, b.deviceName ?? null);
  }

  @Public()
  @Post('refresh')
  @HttpCode(200)
  refresh(@Body() body: unknown) {
    return this.auth.refresh(parseBody(tokenSchema, body).refreshToken);
  }

  @Public()
  @Post('logout')
  @HttpCode(204)
  async logout(@Body() body: unknown) {
    const b = parseBody(logoutSchema, body);
    await this.auth.logout(b.refreshToken, b.pushToken);
  }

  @Post('change-password')
  @HttpCode(204)
  @AuthenticatedOnly()
  @AllowMustChangePassword()
  @UseGuards(ChangePasswordThrottleGuard)
  async changePassword(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    const b = parseBody(changePasswordSchema, body);
    await this.auth.changePassword(req.user.sub, req.user.tid, b.currentPassword, b.newPassword, b.refreshToken);
  }

  @Get('me')
  @AuthenticatedOnly()
  me(@Req() req: { user: AccessClaims }) {
    return req.user;
  }
}
