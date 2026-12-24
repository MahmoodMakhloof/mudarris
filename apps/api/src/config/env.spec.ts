import { randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { ENV_KEYS, loadEnv, loadMigrateEnv } from './env';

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
        EMAIL_FROM: 'مدرِس <no-reply@mudarris.online>',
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

  describe('billing env', () => {
    const paymob = () => ({
      ...valid(),
      BILLING_GATEWAY: 'paymob',
      PAYMOB_API_KEY: 'a',
      PAYMOB_SECRET_KEY: 's',
      PAYMOB_PUBLIC_KEY: 'p',
      PAYMOB_HMAC_SECRET: 'h',
      PAYMOB_INTEGRATION_ID_CARD: '1',
      PAYMOB_INTEGRATION_ID_WALLET: '2',
      PAYMOB_INTEGRATION_ID_INSTAPAY: '3',
      BILLING_ENC_KEY: randomBytes(32).toString('base64'),
      PUBLIC_BASE_URL: 'https://mudarris.online',
    });
    it('defaults to the fake gateway with hourly jobs', () => {
      const e = loadEnv(valid());
      expect(e.BILLING_GATEWAY).toBe('fake');
      expect(e.BILLING_JOB_INTERVAL_MS).toBe(3_600_000);
    });
    it('accepts a full paymob config', () => {
      expect(loadEnv(paymob()).BILLING_GATEWAY).toBe('paymob');
    });
    it('paymob without PAYMOB_HMAC_SECRET fails', () => {
      const rest: Record<string, string> = { ...paymob() };
      delete rest.PAYMOB_HMAC_SECRET;
      expect(() => loadEnv(rest)).toThrow(/PAYMOB_HMAC_SECRET/);
    });
    it('rejects a BILLING_ENC_KEY of the wrong length and a short ADMIN_API_TOKEN', () => {
      expect(() => loadEnv({ ...valid(), BILLING_ENC_KEY: randomBytes(16).toString('base64') })).toThrow(/BILLING_ENC_KEY/);
      expect(() => loadEnv({ ...valid(), ADMIN_API_TOKEN: 'short' })).toThrow(/ADMIN_API_TOKEN/);
      expect(() => loadEnv({ ...valid(), BILLING_JOB_INTERVAL_MS: '1000' })).toThrow();
    });
  });

  describe('.env.example', () => {
    const text = readFileSync(join(__dirname, '../../.env.example'), 'utf8');
    const lines = text.split('\n');
    /** Active (uncommented) and commented-out `KEY=value` entries. */
    const entries = new Map<string, string>();
    for (const l of lines) {
      const m = /^#?\s?([A-Z][A-Z0-9_]+)=(.*)$/.exec(l);
      if (m) entries.set(m[1], m[2]);
    }
    const billingKeys = [
      'BILLING_GATEWAY', 'PAYMOB_API_KEY', 'PAYMOB_SECRET_KEY', 'PAYMOB_PUBLIC_KEY', 'PAYMOB_HMAC_SECRET',
      'PAYMOB_INTEGRATION_ID_CARD', 'PAYMOB_INTEGRATION_ID_WALLET', 'PAYMOB_INTEGRATION_ID_INSTAPAY',
      'BILLING_ENC_KEY', 'PUBLIC_BASE_URL', 'ADMIN_API_TOKEN', 'BILLING_JOBS_ENABLED', 'BILLING_JOB_INTERVAL_MS',
    ];
    it('documents every billing key', () => {
      for (const k of billingKeys) expect(entries.has(k)).toBe(true);
    });
    it('leaves every Paymob key, BILLING_ENC_KEY and ADMIN_API_TOKEN empty', () => {
      for (const k of billingKeys.filter((k) => k.startsWith('PAYMOB_') || k === 'BILLING_ENC_KEY' || k === 'ADMIN_API_TOKEN')) {
        expect(entries.get(k)).toBe('');
      }
    });
    it('parses as a valid env with the fake gateway', () => {
      const env: Record<string, string> = {};
      for (const l of lines) {
        const m = /^([A-Z][A-Z0-9_]+)=(.*)$/.exec(l);
        if (m) env[m[1]] = m[2];
      }
      expect(loadEnv(env).BILLING_GATEWAY).toBe('fake');
    });
  });

  // The production stack only gives the API what deploy/docker-compose.yml lists. Phase 6 added the billing
  // variables to the API and not to that list, so the image (NODE_ENV=production) refused to start.
  describe('deploy files', () => {
    const root = join(__dirname, '../../../..');
    const compose = readFileSync(join(root, 'deploy/docker-compose.yml'), 'utf8');
    const example = readFileSync(join(root, 'deploy/.env.example'), 'utf8');
    /** The `api:` service block, up to the next service. */
    const apiBlock = /\n {2}api:\n([\s\S]*?)\n {2}[a-z]+:\n/.exec(compose)![1];
    const passed = new Set([...apiBlock.matchAll(/^ {6}([A-Z][A-Z0-9_]+):/gm)].map((m) => m[1]));
    const documented = new Set([...example.matchAll(/^#? ?([A-Z][A-Z0-9_]+)=/gm)].map((m) => m[1]));
    /** Not for the production stack: set by the image, refused in production, or one API per Redis. */
    const NOT_PASSED = new Set(['NODE_ENV', 'WEB_DEV_ORIGINS', 'RATE_LIMIT_PREFIX']);

    it('the compose file passes every variable the API reads', () => {
      expect(passed.size).toBeGreaterThan(30);
      expect(ENV_KEYS.filter((k) => !NOT_PASSED.has(k) && !passed.has(k))).toEqual([]);
    });

    it('the compose file passes nothing the API does not read', () => {
      expect([...passed].filter((k) => !ENV_KEYS.includes(k))).toEqual([]);
    });

    it('deploy/.env.example names every variable the compose file substitutes', () => {
      const used = new Set([...compose.matchAll(/\$\{([A-Z][A-Z0-9_]+)/g)].map((m) => m[1]));
      /** Image tags: optional, defaulted in the compose file. */
      const optional = new Set(['API_TAG', 'WEB_TAG']);
      expect([...used].filter((k) => !optional.has(k) && !documented.has(k))).toEqual([]);
    });

    it('the example boots in production once its placeholders are real values', () => {
      const env: Record<string, string> = { NODE_ENV: 'production' };
      for (const l of example.split('\n')) {
        const m = /^([A-Z][A-Z0-9_]+)=(.*)$/.exec(l);
        if (m && ENV_KEYS.includes(m[1])) env[m[1]] = m[2];
      }
      // the placeholders an owner replaces with generated secrets
      Object.assign(env, valid(), { NODE_ENV: 'production', STORAGE_DRIVER: env.STORAGE_DRIVER, BILLING_GATEWAY: env.BILLING_GATEWAY });
      const e = loadEnv(env);
      expect(e.BILLING_GATEWAY).toBe('off');
      expect(e.STORAGE_DRIVER).toBe('s3');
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
    expect(loadEnv({ ...s3, S3_PUBLIC_ENDPOINT: 'https://files.example.com' }).S3_PUBLIC_ENDPOINT).toBe('https://files.example.com');
    expect(loadEnv({ ...s3, S3_PUBLIC_ENDPOINT: '' }).S3_PUBLIC_ENDPOINT).toBeUndefined();
    // A path would be signed and then not found.
    expect(() => loadEnv({ ...s3, S3_PUBLIC_ENDPOINT: 'https://files.example.com/x' })).toThrow(/S3_PUBLIC_ENDPOINT/);
  });

  it('refuses the memory storage driver in production', () => {
    expect(() => loadEnv({ ...valid(), NODE_ENV: 'production' })).toThrow(/STORAGE_DRIVER/);
    expect(() => loadEnv({ ...valid(), NODE_ENV: 'production', STORAGE_DRIVER: 'memory' })).toThrow(/STORAGE_DRIVER/);
  });

  it('refuses the fake billing gateway in production (forged-callback hole)', () => {
    const prod = { ...valid(), NODE_ENV: 'production', STORAGE_DRIVER: 'memory' };
    expect(() => loadEnv({ ...prod, BILLING_GATEWAY: 'fake' })).toThrow(/BILLING_GATEWAY/);
    expect(() => loadEnv({ ...prod })).toThrow(/BILLING_GATEWAY/);
    expect(() => loadEnv({ ...valid(), BILLING_GATEWAY: 'fake' })).not.toThrow();
  });

  it('production boots without any Paymob value when payments are closed (BILLING_GATEWAY=off)', () => {
    const prod = { ...valid(), NODE_ENV: 'production', STORAGE_DRIVER: 's3', S3_BUCKET: 'b', S3_ACCESS_KEY_ID: 'k', S3_SECRET_ACCESS_KEY: 's' };
    expect(loadEnv({ ...prod, BILLING_GATEWAY: 'off' }).BILLING_GATEWAY).toBe('off');
    expect(() => loadEnv({ ...prod, BILLING_GATEWAY: 'closed' })).toThrow(/BILLING_GATEWAY/);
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
    const prod = {
      ...valid(),
      NODE_ENV: 'production',
      STORAGE_DRIVER: 's3',
      S3_BUCKET: 'b',
      S3_ACCESS_KEY_ID: 'k',
      S3_SECRET_ACCESS_KEY: 's',
      // Production refuses the fake billing gateway (Phase 6), so a valid production env carries a paymob config.
      BILLING_GATEWAY: 'paymob',
      PAYMOB_API_KEY: 'a',
      PAYMOB_SECRET_KEY: 's',
      PAYMOB_PUBLIC_KEY: 'p',
      PAYMOB_HMAC_SECRET: 'h',
      PAYMOB_INTEGRATION_ID_CARD: '1',
      PAYMOB_INTEGRATION_ID_WALLET: '2',
      PAYMOB_INTEGRATION_ID_INSTAPAY: '3',
      BILLING_ENC_KEY: randomBytes(32).toString('base64'),
      PUBLIC_BASE_URL: 'https://mudarris.online',
    };
    expect(loadEnv(prod).WEB_DEV_ORIGINS).toEqual([]);
    expect(() => loadEnv({ ...prod, WEB_DEV_ORIGINS: 'http://localhost:3001' })).toThrow(/WEB_DEV_ORIGINS/);
  });
});
