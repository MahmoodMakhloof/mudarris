import { randomBytes } from 'node:crypto';
import { loadEnv, loadMigrateEnv } from './env';

const valid = () => ({
  DATABASE_URL: 'postgres://u:p@localhost:5432/db',
  REDIS_URL: 'redis://localhost:6379',
  JWT_SECRET: 'x'.repeat(32),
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

  it('requires a 32+ char FORM_TOKEN_SECRET', () => {
    expect(() => loadEnv({ ...valid(), FORM_TOKEN_SECRET: 'short' })).toThrow(/FORM_TOKEN_SECRET/);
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
});
