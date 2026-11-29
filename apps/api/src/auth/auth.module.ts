import { Module } from '@nestjs/common';
import { AuthController } from './auth.controller';
import { AuthService } from './auth.service';
import { JwtGuard } from './jwt.guard';
import { LoginThrottleGuard } from './login-throttle.guard';
import { TokensService } from './tokens';

@Module({
  controllers: [AuthController],
  providers: [AuthService, TokensService, JwtGuard, LoginThrottleGuard],
  exports: [TokensService, JwtGuard],
})
export class AuthModule {}
