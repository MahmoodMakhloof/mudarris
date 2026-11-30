import {
  Global,
  Inject,
  Injectable,
  Module,
  OnApplicationShutdown,
} from '@nestjs/common';
import { Kysely } from 'kysely';
import { ENV, Env } from '../config/env.module';
import { assertSafeDbRole } from './assert-role';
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
    {
      provide: KYSELY,
      inject: [ENV],
      useFactory: async (env: Env) => {
        const db = createKysely(env.DATABASE_URL, env.DATABASE_POOL_MAX);
        try {
          await assertSafeDbRole(db);
        } catch (err) {
          await db.destroy();
          throw err;
        }
        return db;
      },
    },
    KyselyShutdown,
  ],
  exports: [KYSELY],
})
export class DbModule {}
