/** Shared by globalSetup and createTestDb. */
export const TEMPLATE_DB = 'mudarris_test_template';

/** The role is cluster-wide, so tests reuse the dev/CI password rather than clobber it (read after dotenv loads). */
export const testAppPassword = (): string => process.env.MUDARRIS_APP_PASSWORD ?? 'mudarris_app_test';

/** Test pools stay small so 4 workers × (owner + app + Nest pool) fit Postgres' default 100 connections. */
export const TEST_POOL_MAX = 4;

export function withDb(url: string, db: string, user?: string, password?: string): string {
  const u = new URL(url);
  u.pathname = `/${db}`;
  if (user) u.username = user;
  if (password) u.password = password;
  return u.toString();
}
