import { Module } from '@nestjs/common';
import { APP_FILTER, APP_GUARD } from '@nestjs/core';
import { ThrottlerGuard, ThrottlerModule } from '@nestjs/throttler';
import type Redis from 'ioredis';
import { AuditModule } from './audit/audit.module';
import { AuthModule } from './auth/auth.module';
import { AllExceptionsFilter } from './common/all-exceptions.filter';
import { ENV, Env } from './config/env.module';
import { EnvModule } from './config/env.module';
import { DbModule } from './db/db.module';
import { HealthController } from './health/health.controller';
import { REDIS, RedisModule } from './redis/redis.module';
import { RedisThrottlerStorage } from './redis/redis-throttler.storage';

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
    AuditModule,
    AuthModule,
  ],
  controllers: [HealthController],
  providers: [
    { provide: APP_FILTER, useClass: AllExceptionsFilter },
    { provide: APP_GUARD, useClass: ThrottlerGuard },
  ],
})
export class AppModule {}
