import { Module } from '@nestjs/common';
import { CLOCK } from '../common/clock';
import { PlanCatalogModule } from '../billing/plan-catalog';
import { EmailModule } from '../email/email.module';
import { CloudflareTurnstileVerifier, TURNSTILE_VERIFIER } from '../registrations/turnstile';
import { AuthController } from './auth.controller';
import { AuthService } from './auth.service';
import { CsrfGuard } from './csrf.guard';
import { ChangePasswordThrottleGuard } from './change-password-throttle.guard';
import { LoginThrottleGuard } from './login-throttle.guard';
import { PasswordResetConfirmThrottleGuard, PasswordResetRequestThrottleGuard } from './password-reset-throttle.guard';
import { PasswordResetController } from './password-reset.controller';
import { PasswordResetService } from './password-reset.service';
import { SignupThrottleGuard } from './signup-throttle.guard';
import { TokensService } from './tokens';
import { WebSessionController } from './web-session.controller';

@Module({
  imports: [EmailModule, PlanCatalogModule],
  controllers: [AuthController, PasswordResetController, WebSessionController],
  providers: [
    AuthService,
    TokensService,
    LoginThrottleGuard,
    SignupThrottleGuard,
    ChangePasswordThrottleGuard,
    PasswordResetService,
    PasswordResetRequestThrottleGuard,
    PasswordResetConfirmThrottleGuard,
    CsrfGuard,
    { provide: CLOCK, useValue: () => Date.now() },
    { provide: TURNSTILE_VERIFIER, useClass: CloudflareTurnstileVerifier },
  ],
  exports: [TokensService, CsrfGuard, PasswordResetService],
})
export class AuthModule {}
