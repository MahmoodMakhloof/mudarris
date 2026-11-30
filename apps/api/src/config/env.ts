import { config as loadDotenv } from 'dotenv';
import { z } from 'zod';

const schema = z
  .object({
    DATABASE_URL: z.string().min(1),
    /** Max connections of the API's pg pool. Unset = the pg default (10); tests use a small pool. */
    DATABASE_POOL_MAX: z.preprocess((v) => (v === '' ? undefined : v), z.coerce.number().int().positive().max(100).optional()),
    REDIS_URL: z.string().min(1),
    JWT_SECRET: z.string().min(32, 'JWT_SECRET must be at least 32 chars'),
    CODE_PEPPER: z.string().min(16, 'CODE_PEPPER must be at least 16 chars'),
    CODE_ENC_KEY: z
      .string()
      .refine((v) => Buffer.from(v, 'base64').length === 32, 'CODE_ENC_KEY must be base64 of 32 bytes'),
    /** Redis key prefix for rate-limit counters (tests use a unique one per app). */
    RATE_LIMIT_PREFIX: z.string().min(1).default('rl'),
    /** Number of reverse-proxy hops in front of the API (Caddy = 1). Unset = ignore X-Forwarded-For. */
    TRUST_PROXY: z.preprocess((v) => (v === '' ? undefined : v), z.coerce.number().int().nonnegative().optional()),
    PORT: z.coerce.number().int().positive().default(3000),
    /** HMAC key for the public registration form token. */
    FORM_TOKEN_SECRET: z.string().min(32, 'FORM_TOKEN_SECRET must be at least 32 chars'),
    /** Cloudflare Turnstile on the public registration form (off by default). */
    TURNSTILE_ENABLED: z
      .enum(['true', 'false'])
      .default('false')
      .transform((v) => v === 'true'),
    TURNSTILE_SECRET: z.preprocess((v) => (v === '' ? undefined : v), z.string().min(1).optional()),
    /** In-process monthly invoice job (InvoiceScheduler); on by default. */
    INVOICE_JOB_ENABLED: z
      .enum(['true', 'false'])
      .default('true')
      .transform((v) => v === 'true'),
    /** How often the invoice job runs (ms, at least one minute). */
    INVOICE_JOB_INTERVAL_MS: z.coerce.number().int().min(60_000).default(3_600_000),
  })
  .refine((e) => !e.TURNSTILE_ENABLED || !!e.TURNSTILE_SECRET, {
    message: 'TURNSTILE_SECRET is required when TURNSTILE_ENABLED=true',
    path: ['TURNSTILE_SECRET'],
  });

export type Env = z.infer<typeof schema>;

/** Validates process.env (after loading a local .env if present). Throws on invalid config. */
export function loadEnv(source: NodeJS.ProcessEnv = process.env): Env {
  if (source === process.env) loadDotenv({ quiet: true });
  const parsed = schema.safeParse(source);
  if (!parsed.success) {
    const issues = parsed.error.issues.map((i) => `${i.path.join('.')}: ${i.message}`).join('; ');
    throw new Error(`Invalid environment: ${issues}`);
  }
  return parsed.data;
}

const migrateSchema = z.object({
  DATABASE_OWNER_URL: z.string().min(1),
  /** Password the migrator sets on mudarris_app. Optional: unset leaves the role password alone. */
  MUDARRIS_APP_PASSWORD: z.string().min(1).optional(),
});

export type MigrateEnv = z.infer<typeof migrateSchema>;

/** Env for the migrator only (owner credentials). The API never reads these. */
export function loadMigrateEnv(source: NodeJS.ProcessEnv = process.env): MigrateEnv {
  if (source === process.env) loadDotenv({ quiet: true });
  const parsed = migrateSchema.safeParse(source);
  if (!parsed.success) {
    const issues = parsed.error.issues.map((i) => `${i.path.join('.')}: ${i.message}`).join('; ');
    throw new Error(`Invalid migrate environment: ${issues}`);
  }
  return parsed.data;
}
