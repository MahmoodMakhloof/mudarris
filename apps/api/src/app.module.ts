import { Module } from '@nestjs/common';
import { EnvModule } from './config/env.module';
import { DbModule } from './db/db.module';
import { HealthController } from './health/health.controller';

@Module({
  imports: [EnvModule, DbModule],
  controllers: [HealthController],
})
export class AppModule {}
