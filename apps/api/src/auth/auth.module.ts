import { Module } from '@nestjs/common';
import { AuthController } from './auth.controller';
import { AuthService } from './auth.service';
import { ChangePasswordThrottleGuard } from './change-password-throttle.guard';
import { LoginThrottleGuard } from './login-throttle.guard';
import { SignupThrottleGuard } from './signup-throttle.guard';
import { TokensService } from './tokens';

@Module({
  controllers: [AuthController],
  providers: [AuthService, TokensService, LoginThrottleGuard, SignupThrottleGuard, ChangePasswordThrottleGuard],
  exports: [TokensService],
})
export class AuthModule {}
