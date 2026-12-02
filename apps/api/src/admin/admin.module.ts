import { Module } from '@nestjs/common';
import { AuthModule } from '../auth/auth.module';
import { CLOCK } from '../common/clock';
import { AdminAuthController } from './admin-auth.controller';
import { AdminAuthService } from './admin-auth.service';
import { AdminJwtGuard } from './admin-jwt.guard';
import { AdminLoginThrottleGuard } from './admin-login-throttle.guard';
import { AdminTenantsController } from './admin-tenants.controller';
import { AdminTenantsService } from './admin-tenants.service';

/** Platform admin identity (login, sessions, AdminJwtGuard) and the admin tenant pages. Separate from staff auth on purpose. */
@Module({
  imports: [AuthModule],
  controllers: [AdminAuthController, AdminTenantsController],
  providers: [
    AdminAuthService,
    AdminJwtGuard,
    AdminLoginThrottleGuard,
    AdminTenantsService,
    { provide: CLOCK, useValue: () => Date.now() },
  ],
  exports: [AdminAuthService, AdminJwtGuard],
})
export class AdminModule {}
