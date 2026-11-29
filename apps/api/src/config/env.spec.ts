import { randomBytes } from 'node:crypto';
import { loadEnv } from './env';

const valid = () => ({
  DATABASE_URL: 'postgres://u:p@localhost:5432/db',
  DATABASE_OWNER_URL: 'postgres://u:p@localhost:5432/db',
  REDIS_URL: 'redis://localhost:6379',
  JWT_SECRET: 'x'.repeat(32),
  CODE_PEPPER: 'p'.repeat(16),
  CODE_ENC_KEY: randomBytes(32).toString('base64'),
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
});
