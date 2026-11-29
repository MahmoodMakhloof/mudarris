import { randomBytes } from 'node:crypto';
import { INestApplication, Type } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { AppModule } from '../../src/app.module';
import { loadEnv } from '../../src/config/env';
import { ENV } from '../../src/config/env.module';
import { applyProxySettings } from '../../src/app.setup';
import type { TestDb } from './db';

/** Boots the full AppModule against the per-spec test database. */
export async function createTestApp(
  tdb: TestDb,
  opts: { trustProxy?: number; controllers?: Type<unknown>[] } = {},
): Promise<{ app: INestApplication; rateLimitPrefix: string }> {
  // Unique per app so parallel specs never share rate-limit counters.
  const rateLimitPrefix = `rl-test-${process.pid}-${randomBytes(3).toString('hex')}`;
  const env = { ...loadEnv(), DATABASE_URL: tdb.appUrl, RATE_LIMIT_PREFIX: rateLimitPrefix, TRUST_PROXY: opts.trustProxy };
  const moduleRef = await Test.createTestingModule({ imports: [AppModule], controllers: opts.controllers ?? [] })
    .overrideProvider(ENV)
    .useValue(env)
    .compile();
  const app = moduleRef.createNestApplication();
  applyProxySettings(app, env);
  await app.init();
  return { app, rateLimitPrefix };
}
