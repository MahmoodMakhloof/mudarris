import { Module } from '@nestjs/common';
import { APP_FILTER, APP_GUARD } from '@nestjs/core';
import { ThrottlerGuard, ThrottlerModule } from '@nestjs/throttler';
import type Redis from 'ioredis';
import { ActivityModule } from './activity/activity.module';
import { AdminModule } from './admin/admin.module';
import { AuditModule } from './audit/audit.module';
import { JwtGuard } from './auth/jwt.guard';
import { AuthModule } from './auth/auth.module';
import { BillingModule } from './billing/billing.module';
import { AllExceptionsFilter } from './common/all-exceptions.filter';
import { ENV, Env } from './config/env.module';
import { EnvModule } from './config/env.module';
import { DbModule } from './db/db.module';
import { EmailModule } from './email/email.module';
import { HealthController } from './health/health.controller';
import { PermissionGuard } from './permissions/permission.guard';
import { AccessCodesModule } from './access-codes/access-codes.module';
import { ExamsModule } from './exams/exams.module';
import { FamilyModule } from './family/family.module';
import { GroupsModule } from './groups/groups.module';
import { LessonsModule } from './lessons/lessons.module';
import { MoneyModule } from './money/money.module';
import { JobsModule } from './jobs/jobs.module';
import { NotificationsModule } from './notifications/notifications.module';
import { PublicModule } from './public/public.module';
import { ConsentModule } from './consent/consent.module';
import { PrivacyModule } from './privacy/privacy.module';
import { RegistrationsModule } from './registrations/registrations.module';
import { SessionsModule } from './sessions/sessions.module';
import { SettingsModule } from './settings/settings.module';
import { StorageModule } from './storage/storage.module';
import { StaffModule } from './staff/staff.module';
import { StudentsModule } from './students/students.module';
import { SyncModule } from './sync/sync.module';
import { REDIS, RedisModule } from './redis/redis.module';
import { RedisThrottlerStorage } from './redis/redis-throttler.storage';
import { RateLimitModule } from './rate-limit/rate-limit.module';

@Module({
  imports: [
    EnvModule,
    DbModule,
    RedisModule,
    // Generous global default; sensitive routes add their own tighter limits.
    ThrottlerModule.forRootAsync({
      inject: [REDIS, ENV],
      useFactory: (redis: Redis, env: Env) => ({
        throttlers: [{ ttl: 60_000, limit: 600 }],
        storage: new RedisThrottlerStorage(redis, env.RATE_LIMIT_PREFIX),
      }),
    }),
    RateLimitModule,
    StorageModule,
    AuditModule,
    EmailModule,
    AuthModule,
    StaffModule,
    ActivityModule,
    AccessCodesModule,
    StudentsModule,
    FamilyModule,
    SettingsModule,
    GroupsModule,
    LessonsModule,
    ExamsModule,
    SessionsModule,
    ConsentModule,
    PrivacyModule,
    RegistrationsModule,
    PublicModule,
    MoneyModule,
    NotificationsModule,
    JobsModule,
    BillingModule,
    AdminModule,
    SyncModule,
  ],
  controllers: [HealthController],
  providers: [
    { provide: APP_FILTER, useClass: AllExceptionsFilter },
    { provide: APP_GUARD, useClass: ThrottlerGuard },
    // Authentication then authorisation for every route; opt out with @Public().
    { provide: APP_GUARD, useClass: JwtGuard },
    { provide: APP_GUARD, useClass: PermissionGuard },
  ],
})
export class AppModule {}
