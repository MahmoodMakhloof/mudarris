import { Module } from '@nestjs/common';
import { AuthModule } from '../auth/auth.module';
import { CLOCK } from '../common/clock';
import { AdminAuthController } from './admin-auth.controller';
import { AdminAuthService } from './admin-auth.service';
import { AdminJwtGuard } from './admin-jwt.guard';
import { AdminLoginThrottleGuard } from './admin-login-throttle.guard';

/** Platform admin identity (login, sessions, AdminJwtGuard). Separate from staff auth on purpose. */
@Module({
  imports: [AuthModule],
  controllers: [AdminAuthController],
  providers: [
    AdminAuthService,
    AdminJwtGuard,
    AdminLoginThrottleGuard,
    { provide: CLOCK, useValue: () => Date.now() },
  ],
  exports: [AdminAuthService, AdminJwtGuard],
})
export class AdminModule {}
