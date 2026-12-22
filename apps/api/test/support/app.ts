import { randomBytes } from 'node:crypto';
import { INestApplication, Provider, Type } from '@nestjs/common';
import { WsAdapter } from '@nestjs/platform-ws';
import { Test } from '@nestjs/testing';
import { AppModule } from '../../src/app.module';
import { type Env, loadEnv } from '../../src/config/env';
import { ENV } from '../../src/config/env.module';
import { applyBodyParsers, applyHttpDefaults, applyProxySettings } from '../../src/app.setup';
import { EMAIL_SENDER } from '../../src/email/email-sender';
import { PUSH_SENDER } from '../../src/notifications/push/push-sender';
import { SyncModule } from '../../src/sync/sync.module';
import type { TestDb } from './db';
import { TEST_POOL_MAX } from './db-names';
import { FakeEmailSender, FakePushSender } from './fakes';

/**
 * Boots the full AppModule against the per-spec test database. Extra `providers`
 * (e.g. test-only command handlers) live in the root test module, which also
 * imports SyncModule (the same singleton AppModule uses) so they can inject its registries.
 */
export async function createTestApp(
  tdb: TestDb,
  opts: {
    trustProxy?: number;
    controllers?: Type<unknown>[];
    providers?: Provider[];
    /** Env overrides applied after loadEnv() (e.g. TURNSTILE_ENABLED). The invoice job is off unless enabled here. */
    env?: Partial<Env>;
    /** Replaces existing providers (e.g. CLOCK, TURNSTILE_VERIFIER). PUSH_SENDER / EMAIL_SENDER default to a fresh FakePushSender / FakeEmailSender (`app.get(...)`). */
    overrides?: { token: unknown; value: unknown }[];
  } = {},
): Promise<{ app: INestApplication; rateLimitPrefix: string }> {
  // Unique per app so parallel specs never share rate-limit counters.
  const rateLimitPrefix = `rl-test-${process.pid}-${randomBytes(3).toString('hex')}`;
  const env = { ...loadEnv(), DATABASE_URL: tdb.appUrl, RATE_LIMIT_PREFIX: rateLimitPrefix, TRUST_PROXY: opts.trustProxy, INVOICE_JOB_ENABLED: false, PUSH_WORKER_ENABLED: false, SUMMARY_JOB_ENABLED: false, RETENTION_JOB_ENABLED: false, STORAGE_DRIVER: 'memory' as const, DATABASE_POOL_MAX: TEST_POOL_MAX, ...opts.env };
  let builder = Test.createTestingModule({
    imports: [AppModule, SyncModule],
    controllers: opts.controllers ?? [],
    providers: opts.providers ?? [],
  })
    .overrideProvider(ENV)
    .useValue(env);
  const overrides = opts.overrides ?? [];
  // No network in tests: push always goes to a fake unless a spec supplies its own sender.
  if (!overrides.some((o) => o.token === PUSH_SENDER)) builder = builder.overrideProvider(PUSH_SENDER).useValue(new FakePushSender());
  if (!overrides.some((o) => o.token === EMAIL_SENDER)) builder = builder.overrideProvider(EMAIL_SENDER).useValue(new FakeEmailSender());
  for (const o of overrides) builder = builder.overrideProvider(o.token).useValue(o.value);
  const moduleRef = await builder.compile();
  const app = moduleRef.createNestApplication();
  app.useWebSocketAdapter(new WsAdapter(app));
  applyHttpDefaults(app);
  applyProxySettings(app, env);
  applyBodyParsers(app);
  await app.init();
  return { app, rateLimitPrefix };
}
