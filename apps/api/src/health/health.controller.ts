import { Controller, Get, Inject } from '@nestjs/common';
import { SkipThrottle } from '@nestjs/throttler';
import { Kysely, sql } from 'kysely';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';

@SkipThrottle()
@Controller('health')
export class HealthController {
  constructor(@Inject(KYSELY) private readonly db: Kysely<DB>) {}

  @Get()
  async check() {
    await sql`select 1`.execute(this.db);
    return { status: 'ok', db: 'ok' };
  }
}
