import { Module } from '@nestjs/common';
import { AuthModule } from '../auth/auth.module';
import { BillingModule } from '../billing/billing.module';
import { CLOCK } from '../common/clock';
import { AdminAuthController } from './admin-auth.controller';
import { AdminAuthService } from './admin-auth.service';
import { AdminJwtGuard } from './admin-jwt.guard';
import { AdminLoginThrottleGuard } from './admin-login-throttle.guard';
import { AdminMetricsService } from './admin-metrics.service';
import { AdminTenantsController } from './admin-tenants.controller';
import { AdminTenantsService } from './admin-tenants.service';
import { AdminAnyGuard } from './admin-any.guard';
import { AdminController } from './admin.controller';
import { AdminConsentController } from './admin-consent.controller';
import { AdminConsentService } from './admin-consent.service';
import { AdminContactController } from './admin-contact.controller';
import { AdminPlansController } from './admin-plans.controller';
import { AdminPlansService } from './admin-plans.service';
import { AdminGuard } from './admin.guard';
import { ADMIN_READ_REPO, KyselyAdminReadRepo } from './admin.read';
import { AdminService } from './admin.service';

/**
 * Platform admin. Phase 5: admin identity (login, sessions, AdminJwtGuard) and the admin tenant pages
 * (GET /admin/tenants*, /admin/stats). Phase 6: billing admin (the same session or the
 * shared ADMIN_API_TOKEN, AdminAnyGuard); its billing-flavoured tenant list/detail live under /admin/billing/tenants* so they do not shadow Phase 5's.
 * Separate from staff auth on purpose.
 */
@Module({
  imports: [AuthModule, BillingModule],
  controllers: [AdminAuthController, AdminTenantsController, AdminController, AdminPlansController, AdminConsentController, AdminContactController],
  providers: [
    AdminAuthService,
    AdminJwtGuard,
    AdminLoginThrottleGuard,
    AdminTenantsService,
    { provide: CLOCK, useValue: () => Date.now() },
    AdminGuard,
    AdminAnyGuard,
    AdminService,
    AdminPlansService,
    AdminConsentService,
    AdminMetricsService,
    { provide: ADMIN_READ_REPO, useClass: KyselyAdminReadRepo },
  ],
  exports: [AdminAuthService, AdminJwtGuard],
})
export class AdminModule {}
