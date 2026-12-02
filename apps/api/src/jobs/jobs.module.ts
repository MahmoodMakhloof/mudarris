import { Module } from '@nestjs/common';
import { CLOCK } from '../common/clock';
import { RetentionJob } from './retention.job';
import { RetentionScheduler } from './retention.scheduler';

/** Background maintenance jobs (AuditModule, DbModule and EnvModule are global). */
@Module({ providers: [RetentionJob, RetentionScheduler, { provide: CLOCK, useValue: () => Date.now() }], exports: [RetentionJob] })
export class JobsModule {}
