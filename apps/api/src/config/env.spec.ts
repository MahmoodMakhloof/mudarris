import { randomBytes } from 'node:crypto';
import { loadEnv, loadMigrateEnv } from './env';

const valid = () => ({
  DATABASE_URL: 'postgres://u:p@localhost:5432/db',
  REDIS_URL: 'redis://localhost:6379',
  JWT_SECRET: 'x'.repeat(32),
  ADMIN_JWT_SECRET: 'a'.repeat(32),
  CODE_PEPPER: 'p'.repeat(16),
  CODE_ENC_KEY: randomBytes(32).toString('base64'),
  FORM_TOKEN_SECRET: 'f'.repeat(32),
});

describe('loadEnv', () => {
  it('parses a valid env and defaults PORT', () => {
    expect(loadEnv(valid()).PORT).toBe(3000);
  });

  it('fails fast when a variable is missing', () => {
    const rest: Record<string, string | undefined> = { ...valid(), JWT_SECRET: undefined };
    expect(() => loadEnv(rest)).toThrow(/JWT_SECRET/);
  });

  it('rejects CODE_ENC_KEY that is not 32 bytes', () => {
    const env = { ...valid(), CODE_ENC_KEY: randomBytes(16).toString('base64') };
    expect(() => loadEnv(env)).toThrow(/CODE_ENC_KEY/);
  });

  it('requires TURNSTILE_SECRET only when Turnstile is enabled', () => {
    expect(loadEnv(valid()).TURNSTILE_ENABLED).toBe(false);
    expect(() => loadEnv({ ...valid(), TURNSTILE_ENABLED: 'true' })).toThrow(/TURNSTILE_SECRET/);
    expect(loadEnv({ ...valid(), TURNSTILE_ENABLED: 'true', TURNSTILE_SECRET: 's' }).TURNSTILE_ENABLED).toBe(true);
  });

  it('defaults the invoice job to enabled, hourly, and rejects an interval under one minute', () => {
    expect(loadEnv(valid())).toMatchObject({ INVOICE_JOB_ENABLED: true, INVOICE_JOB_INTERVAL_MS: 3_600_000 });
    expect(loadEnv({ ...valid(), INVOICE_JOB_ENABLED: 'false', INVOICE_JOB_INTERVAL_MS: '60000' })).toMatchObject({
      INVOICE_JOB_ENABLED: false,
      INVOICE_JOB_INTERVAL_MS: 60_000,
    });
    expect(() => loadEnv({ ...valid(), INVOICE_JOB_INTERVAL_MS: '59999' })).toThrow(/INVOICE_JOB_INTERVAL_MS/);
    expect(() => loadEnv({ ...valid(), INVOICE_JOB_ENABLED: 'yes' })).toThrow(/INVOICE_JOB_ENABLED/);
  });

  describe('notification env', () => {
    const fcmJson = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64');
    const sa = { project_id: 'p', client_email: 'e@x', private_key: 'k' };

    it('defaults match the table', () => {
      expect(loadEnv(valid())).toMatchObject({
        PUSH_WORKER_ENABLED: true,
        PUSH_WORKER_INTERVAL_MS: 2000,
        PUSH_PROVIDER: 'log',
        SUMMARY_JOB_ENABLED: true,
        SUMMARY_JOB_INTERVAL_MS: 300_000,
        RETENTION_JOB_ENABLED: true,
        RETENTION_JOB_INTERVAL_MS: 21_600_000,
        EMAIL_PROVIDER: 'log',
        EMAIL_FROM: 'مدرّس <no-reply@mudarris.online>',
        APP_WEB_URL: 'https://mudarris.online',
      });
    });

    it('PUSH_PROVIDER=fcm needs a parseable service account with the three keys', () => {
      expect(() => loadEnv({ ...valid(), PUSH_PROVIDER: 'fcm' })).toThrow(/Invalid environment/);
      expect(() => loadEnv({ ...valid(), PUSH_PROVIDER: 'fcm', FCM_SERVICE_ACCOUNT_B64: fcmJson({}) })).toThrow(/Invalid environment/);
      expect(() => loadEnv({ ...valid(), PUSH_PROVIDER: 'fcm', FCM_SERVICE_ACCOUNT_B64: Buffer.from('not json').toString('base64') })).toThrow(/Invalid environment/);
      expect(loadEnv({ ...valid(), PUSH_PROVIDER: 'fcm', FCM_SERVICE_ACCOUNT_B64: fcmJson(sa) }).PUSH_PROVIDER).toBe('fcm');
    });

    it('EMAIL_PROVIDER=resend needs RESEND_API_KEY', () => {
      expect(() => loadEnv({ ...valid(), EMAIL_PROVIDER: 'resend' })).toThrow(/RESEND_API_KEY/);
      expect(loadEnv({ ...valid(), EMAIL_PROVIDER: 'resend', RESEND_API_KEY: 're_x' }).EMAIL_PROVIDER).toBe('resend');
    });

    it('APP_WEB_URL must be https without a trailing slash', () => {
      expect(() => loadEnv({ ...valid(), APP_WEB_URL: 'http://x' })).toThrow(/APP_WEB_URL/);
      expect(() => loadEnv({ ...valid(), APP_WEB_URL: 'https://x.com/' })).toThrow(/APP_WEB_URL/);
      expect(loadEnv({ ...valid(), APP_WEB_URL: 'https://x.com' }).APP_WEB_URL).toBe('https://x.com');
    });

    it('enforces interval floors', () => {
      expect(() => loadEnv({ ...valid(), PUSH_WORKER_INTERVAL_MS: '499' })).toThrow(/PUSH_WORKER_INTERVAL_MS/);
      expect(() => loadEnv({ ...valid(), SUMMARY_JOB_INTERVAL_MS: '59999' })).toThrow(/SUMMARY_JOB_INTERVAL_MS/);
      expect(() => loadEnv({ ...valid(), RETENTION_JOB_INTERVAL_MS: '59999' })).toThrow(/RETENTION_JOB_INTERVAL_MS/);
    });
  });

  it('requires a 32+ char FORM_TOKEN_SECRET', () => {
    expect(() => loadEnv({ ...valid(), FORM_TOKEN_SECRET: 'short' })).toThrow(/FORM_TOKEN_SECRET/);
  });

  it('requires a 32+ char ADMIN_JWT_SECRET that differs from JWT_SECRET', () => {
    const rest: Record<string, string | undefined> = { ...valid(), ADMIN_JWT_SECRET: undefined };
    expect(() => loadEnv(rest)).toThrow(/ADMIN_JWT_SECRET/);
    expect(() => loadEnv({ ...valid(), ADMIN_JWT_SECRET: 'short' })).toThrow(/ADMIN_JWT_SECRET/);
    expect(() => loadEnv({ ...valid(), ADMIN_JWT_SECRET: 'x'.repeat(32) })).toThrow(/ADMIN_JWT_SECRET must differ/);
  });

  it('API env needs no owner credentials and does not expose them', () => {
    const env = loadEnv({ ...valid(), DATABASE_OWNER_URL: 'postgres://o', MUDARRIS_APP_PASSWORD: 'x' });
    expect(env).not.toHaveProperty('DATABASE_OWNER_URL');
    expect(env).not.toHaveProperty('MUDARRIS_APP_PASSWORD');
  });

  it('migrate env requires only the owner URL', () => {
    expect(loadMigrateEnv({ DATABASE_OWNER_URL: 'postgres://o' }).DATABASE_OWNER_URL).toBe('postgres://o');
    expect(() => loadMigrateEnv({})).toThrow(/DATABASE_OWNER_URL/);
  });

  it('defaults STORAGE_DRIVER to memory and requires S3 settings for s3', () => {
    expect(loadEnv(valid())).toMatchObject({ STORAGE_DRIVER: 'memory', S3_REGION: 'us-east-1', S3_FORCE_PATH_STYLE: false });
    expect(() => loadEnv({ ...valid(), STORAGE_DRIVER: 's3' })).toThrow(/S3_BUCKET/);
    const s3 = { ...valid(), STORAGE_DRIVER: 's3', S3_ENDPOINT: 'http://m:9000', S3_BUCKET: 'b', S3_ACCESS_KEY_ID: 'k', S3_SECRET_ACCESS_KEY: 's', S3_FORCE_PATH_STYLE: 'true' };
    expect(loadEnv(s3)).toMatchObject({ STORAGE_DRIVER: 's3', S3_BUCKET: 'b', S3_FORCE_PATH_STYLE: true });
    expect(() => loadEnv({ ...s3, STORAGE_DRIVER: 'disk' })).toThrow(/STORAGE_DRIVER/);
  });

  it('refuses the memory storage driver in production', () => {
    expect(() => loadEnv({ ...valid(), NODE_ENV: 'production' })).toThrow(/STORAGE_DRIVER/);
    expect(() => loadEnv({ ...valid(), NODE_ENV: 'production', STORAGE_DRIVER: 'memory' })).toThrow(/STORAGE_DRIVER/);
  });
  it('WEB_COOKIE_PATH_PREFIX: defaults to /api, accepts empty or a clean path, rejects junk', () => {
    expect(loadEnv(valid()).WEB_COOKIE_PATH_PREFIX).toBe('/api');
    expect(loadEnv({ ...valid(), WEB_COOKIE_PATH_PREFIX: '' }).WEB_COOKIE_PATH_PREFIX).toBe('');
    expect(loadEnv({ ...valid(), WEB_COOKIE_PATH_PREFIX: '/v1/api' }).WEB_COOKIE_PATH_PREFIX).toBe('/v1/api');
    for (const bad of ['api', '/api/', '/a;b', '/a b', '/a,b']) {
      expect(() => loadEnv({ ...valid(), WEB_COOKIE_PATH_PREFIX: bad })).toThrow(/WEB_COOKIE_PATH_PREFIX/);
    }
  });

  it('WEB_DEV_ORIGINS: a comma list of origins, empty by default, refused in production', () => {
    expect(loadEnv(valid()).WEB_DEV_ORIGINS).toEqual([]);
    expect(loadEnv({ ...valid(), WEB_DEV_ORIGINS: '' }).WEB_DEV_ORIGINS).toEqual([]);
    expect(
      loadEnv({ ...valid(), WEB_DEV_ORIGINS: 'http://localhost:3001, http://localhost:8080' }).WEB_DEV_ORIGINS,
    ).toEqual(['http://localhost:3001', 'http://localhost:8080']);
    for (const bad of ['localhost:3001', 'http://localhost:3001/', 'http://localhost/x', '*']) {
      expect(() => loadEnv({ ...valid(), WEB_DEV_ORIGINS: bad })).toThrow(/WEB_DEV_ORIGINS/);
    }
    const prod = { ...valid(), NODE_ENV: 'production', STORAGE_DRIVER: 's3', S3_BUCKET: 'b', S3_ACCESS_KEY_ID: 'k', S3_SECRET_ACCESS_KEY: 's' };
    expect(loadEnv(prod).WEB_DEV_ORIGINS).toEqual([]);
    expect(() => loadEnv({ ...prod, WEB_DEV_ORIGINS: 'http://localhost:3001' })).toThrow(/WEB_DEV_ORIGINS/);
  });
});
