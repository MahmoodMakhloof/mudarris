import { config as loadDotenv } from 'dotenv';
import { z } from 'zod';

const opt = <T extends z.ZodType>(t: T) => z.preprocess((v) => (v === '' ? undefined : v), t.optional());

const schema = z
  .object({
    DATABASE_URL: z.string().min(1),
    /** Max connections of the API's pg pool. Unset = the pg default (10); tests use a small pool. */
    DATABASE_POOL_MAX: z.preprocess((v) => (v === '' ? undefined : v), z.coerce.number().int().positive().max(100).optional()),
    REDIS_URL: z.string().min(1),
    JWT_SECRET: z.string().min(32, 'JWT_SECRET must be at least 32 chars'),
    /** HS256 key of platform admin access tokens; must differ from JWT_SECRET (no token confusion). */
    ADMIN_JWT_SECRET: z.string().min(32, 'ADMIN_JWT_SECRET must be at least 32 chars'),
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
    /** Push delivery worker (PushWorker). */
    PUSH_WORKER_ENABLED: z.enum(['true', 'false']).default('true').transform((v) => v === 'true'),
    PUSH_WORKER_INTERVAL_MS: z.coerce.number().int().min(500).default(2000),
    PUSH_PROVIDER: z.enum(['fcm', 'log']).default('log'),
    /** base64 of the Firebase service-account JSON; required iff PUSH_PROVIDER=fcm. */
    FCM_SERVICE_ACCOUNT_B64: opt(z.string().min(1)),
    SUMMARY_JOB_ENABLED: z.enum(['true', 'false']).default('true').transform((v) => v === 'true'),
    SUMMARY_JOB_INTERVAL_MS: z.coerce.number().int().min(60_000).default(300_000),
    RETENTION_JOB_ENABLED: z.enum(['true', 'false']).default('true').transform((v) => v === 'true'),
    RETENTION_JOB_INTERVAL_MS: z.coerce.number().int().min(60_000).default(21_600_000),
    EMAIL_PROVIDER: z.enum(['resend', 'log']).default('log'),
    RESEND_API_KEY: opt(z.string().min(1)),
    EMAIL_FROM: z.string().min(1).default('مدرِس <no-reply@mudarris.online>'),
    /** Public web app base URL (password-reset links): https, no trailing slash. */
    APP_WEB_URL: z
      .string()
      .default('https://mudarris.online')
      .refine((v) => /^https:\/\/[^/\s]+(\/[^\s]*[^/\s])?$/.test(v), 'APP_WEB_URL must be an https URL without a trailing slash'),
    /**
     * Path the browser sees the API under (Caddy strips it): the web refresh cookie is scoped to
     * `${WEB_COOKIE_PATH_PREFIX}/auth/web`. Empty = the API is served at the root.
     */
    WEB_COOKIE_PATH_PREFIX: z
      .string()
      .default('/api')
      .refine((v) => /^(\/[A-Za-z0-9._~-]+)*$/.test(v), 'WEB_COOKIE_PATH_PREFIX must be empty or a path like /api'),
    /**
     * Extra web origins (comma list, e.g. http://localhost:3001) the CSRF guard accepts besides APP_WEB_URL.
     * Dev only: refused when NODE_ENV=production.
     */
    WEB_DEV_ORIGINS: z
      .string()
      .default('')
      .transform((v) => v.split(',').map((s) => s.trim()).filter(Boolean))
      .refine(
        (list) => list.every((o) => /^https?:\/\/[^/\s,]+$/.test(o)),
        'WEB_DEV_ORIGINS must be a comma list of origins (scheme://host[:port], no path)',
      ),
    NODE_ENV: z.string().optional(),
    /** Object storage for exam images/files. `memory` is in-process (dev/tests only; refused in production). */
    STORAGE_DRIVER: z.enum(['s3', 'memory']).default('memory'),
    S3_ENDPOINT: opt(z.string().min(1)),
    /**
     * Where phones reach the same bucket, when the API itself uses another address (the file server beside it on the
     * compose network, deploy/docker-compose.yml). Only signed links carry it. Unset = S3_ENDPOINT.
     */
    S3_PUBLIC_ENDPOINT: opt(z.string().regex(/^https?:\/\/[^/\s]+$/, 'S3_PUBLIC_ENDPOINT must be an origin (scheme://host[:port])')),
    S3_REGION: z.string().min(1).default('us-east-1'),
    S3_BUCKET: opt(z.string().min(1)),
    S3_ACCESS_KEY_ID: opt(z.string().min(1)),
    S3_SECRET_ACCESS_KEY: opt(z.string().min(1)),
    /** true for MinIO and other path-style endpoints. */
    S3_FORCE_PATH_STYLE: z
      .enum(['true', 'false'])
      .default('false')
      .transform((v) => v === 'true'),
    /**
     * Billing (Phase 6). `paymob` is the live gateway and needs the PAYMOB_* set below. `off` takes no payment
     * at all: checkout answers 503 payments_closed and the billing job does not run, so no trial expires and
     * nobody is suspended. It is how production runs before the Paymob account exists. `fake` is for dev and
     * tests only (refused in production).
     */
    BILLING_GATEWAY: z.enum(['fake', 'paymob', 'off']).default('fake'),
    PAYMOB_API_KEY: opt(z.string().min(1)),
    PAYMOB_SECRET_KEY: opt(z.string().min(1)),
    PAYMOB_PUBLIC_KEY: opt(z.string().min(1)),
    PAYMOB_HMAC_SECRET: opt(z.string().min(1)),
    PAYMOB_INTEGRATION_ID_CARD: opt(z.coerce.number().int().positive()),
    PAYMOB_INTEGRATION_ID_WALLET: opt(z.coerce.number().int().positive()),
    PAYMOB_INTEGRATION_ID_INSTAPAY: opt(z.coerce.number().int().positive()),
    BILLING_ENC_KEY: opt(z.string().refine((v) => Buffer.from(v, 'base64').length === 32, 'BILLING_ENC_KEY must be base64 of 32 bytes')),
    PUBLIC_BASE_URL: opt(z.string().min(1)),
    ADMIN_API_TOKEN: opt(z.string().min(32, 'ADMIN_API_TOKEN must be at least 32 chars')),
    BILLING_JOBS_ENABLED: z.enum(['true', 'false']).default('true').transform((v) => v === 'true'),
    BILLING_JOB_INTERVAL_MS: z.coerce.number().int().min(60_000).default(3_600_000),
  })
  .refine((e) => !e.TURNSTILE_ENABLED || !!e.TURNSTILE_SECRET, {
    message: 'TURNSTILE_SECRET is required when TURNSTILE_ENABLED=true',
    path: ['TURNSTILE_SECRET'],
  })
  .superRefine((e, ctx) => {
    if (e.ADMIN_JWT_SECRET === e.JWT_SECRET) {
      ctx.addIssue({ code: 'custom', path: ['ADMIN_JWT_SECRET'], message: 'ADMIN_JWT_SECRET must differ from JWT_SECRET' });
    }
    if (e.PUSH_PROVIDER === 'fcm') {
      const issue = (message: string) => ctx.addIssue({ code: 'custom', path: ['FCM_SERVICE_ACCOUNT_B64'], message });
      if (!e.FCM_SERVICE_ACCOUNT_B64) issue('FCM_SERVICE_ACCOUNT_B64 is required when PUSH_PROVIDER=fcm');
      else {
        let sa: unknown;
        try {
          sa = JSON.parse(Buffer.from(e.FCM_SERVICE_ACCOUNT_B64, 'base64').toString('utf8'));
        } catch {
          issue('FCM_SERVICE_ACCOUNT_B64 must be base64 of valid JSON');
        }
        if (sa !== undefined) {
          const o = sa as Record<string, unknown> | null;
          for (const k of ['project_id', 'client_email', 'private_key']) {
            if (typeof o?.[k] !== 'string' || !o[k]) issue(`FCM_SERVICE_ACCOUNT_B64 JSON is missing ${k}`);
          }
        }
      }
    }
    if (e.BILLING_GATEWAY === 'fake' && e.NODE_ENV === 'production') {
      // The fake gateway's HMAC secret is public: a teacher could forge a "paid" callback for a free subscription.
      ctx.addIssue({ code: 'custom', path: ['BILLING_GATEWAY'], message: 'BILLING_GATEWAY=fake is not allowed in production (set BILLING_GATEWAY=paymob, or off until payments open)' });
    }
    if (e.BILLING_GATEWAY === 'paymob') {
      for (const k of [
        'PAYMOB_API_KEY', 'PAYMOB_SECRET_KEY', 'PAYMOB_PUBLIC_KEY', 'PAYMOB_HMAC_SECRET',
        'PAYMOB_INTEGRATION_ID_CARD', 'PAYMOB_INTEGRATION_ID_WALLET', 'PAYMOB_INTEGRATION_ID_INSTAPAY',
        'BILLING_ENC_KEY', 'PUBLIC_BASE_URL',
      ] as const) {
        if (!e[k]) ctx.addIssue({ code: 'custom', path: [k], message: `${k} is required when BILLING_GATEWAY=paymob` });
      }
    }
    if (e.EMAIL_PROVIDER === 'resend' && !e.RESEND_API_KEY) {
      ctx.addIssue({ code: 'custom', path: ['RESEND_API_KEY'], message: 'RESEND_API_KEY is required when EMAIL_PROVIDER=resend' });
    }
    if (e.WEB_DEV_ORIGINS.length > 0 && e.NODE_ENV === 'production') {
      ctx.addIssue({ code: 'custom', path: ['WEB_DEV_ORIGINS'], message: 'WEB_DEV_ORIGINS is not allowed in production' });
    }
    if (e.STORAGE_DRIVER === 'memory' && e.NODE_ENV === 'production') {
      ctx.addIssue({ code: 'custom', path: ['STORAGE_DRIVER'], message: 'STORAGE_DRIVER=memory is not allowed in production' });
    }
    if (e.STORAGE_DRIVER === 's3') {
      for (const k of ['S3_BUCKET', 'S3_ACCESS_KEY_ID', 'S3_SECRET_ACCESS_KEY'] as const) {
        if (!e[k]) ctx.addIssue({ code: 'custom', path: [k], message: `${k} is required when STORAGE_DRIVER=s3` });
      }
    }
  });

export type Env = z.infer<typeof schema>;

/** Every variable the API reads (deploy/docker-compose.yml must pass each one on: env.spec.ts checks it). */
export const ENV_KEYS: readonly string[] = Object.keys(schema.shape);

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
