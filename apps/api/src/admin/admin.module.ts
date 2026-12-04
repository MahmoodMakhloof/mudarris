import { Module } from '@nestjs/common';
import { BillingModule } from '../billing/billing.module';
import { AdminMetricsService } from './admin-metrics.service';
import { AdminController } from './admin.controller';
import { AdminGuard } from './admin.guard';
import { ADMIN_READ_REPO, KyselyAdminReadRepo } from './admin.read';
import { AdminService } from './admin.service';

@Module({
  imports: [BillingModule],
  controllers: [AdminController],
  providers: [AdminGuard, AdminService, AdminMetricsService, { provide: ADMIN_READ_REPO, useClass: KyselyAdminReadRepo }],
})
export class AdminModule {}
