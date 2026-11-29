import { Global, Inject, Injectable, Module, OnApplicationShutdown } from '@nestjs/common';
import { Kysely } from 'kysely';
import { ENV, Env } from '../config/env.module';
import { createKysely, KYSELY } from './kysely';
import type { DB } from './schema';

@Injectable()
class KyselyShutdown implements OnApplicationShutdown {
  constructor(@Inject(KYSELY) private readonly db: Kysely<DB>) {}
  async onApplicationShutdown() {
    await this.db.destroy();
  }
}

/** Kysely over pg, connecting as the non-bypass mudarris_app role (DATABASE_URL). */
@Global()
@Module({
  providers: [
    { provide: KYSELY, inject: [ENV], useFactory: (env: Env) => createKysely(env.DATABASE_URL) },
    KyselyShutdown,
  ],
  exports: [KYSELY],
})
export class DbModule {}
