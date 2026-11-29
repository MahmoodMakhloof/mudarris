import { Global, Inject, Injectable, Module, OnApplicationShutdown } from '@nestjs/common';
import { Pool } from 'pg';
import { loadEnv } from '../config/env';

export const PG_POOL = Symbol('PG_POOL');

@Injectable()
class PoolShutdown implements OnApplicationShutdown {
  constructor(@Inject(PG_POOL) private readonly pool: Pool) {}
  async onApplicationShutdown() {
    await this.pool.end();
  }
}

/** Minimal pg pool. Task 2 replaces this with the Kysely provider. */
@Global()
@Module({
  providers: [
    { provide: PG_POOL, useFactory: () => new Pool({ connectionString: loadEnv().DATABASE_URL }) },
    PoolShutdown,
  ],
  exports: [PG_POOL],
})
export class DatabaseModule {}
