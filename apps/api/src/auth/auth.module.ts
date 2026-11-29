import { Module } from '@nestjs/common';
import { AuthController } from './auth.controller';
import { AuthService } from './auth.service';
import { LoginThrottleGuard } from './login-throttle.guard';
import { TokensService } from './tokens';

@Module({
  controllers: [AuthController],
  providers: [AuthService, TokensService, LoginThrottleGuard],
  exports: [TokensService],
})
export class AuthModule {}
