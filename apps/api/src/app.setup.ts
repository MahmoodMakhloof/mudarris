import type { INestApplication } from '@nestjs/common';
import type { Env } from './config/env';

/**
 * Trust exactly N reverse-proxy hops for req.ip. A hop count (never `true`) so a
 * client-supplied X-Forwarded-For cannot spoof its way past per-IP rate limits.
 */
export function applyProxySettings(app: INestApplication, env: Pick<Env, 'TRUST_PROXY'>): void {
  if (env.TRUST_PROXY !== undefined) {
    (app.getHttpAdapter().getInstance() as { set(k: string, v: unknown): void }).set('trust proxy', env.TRUST_PROXY);
  }
}
