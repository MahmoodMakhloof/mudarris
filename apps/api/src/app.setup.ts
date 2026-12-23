import type { INestApplication } from '@nestjs/common';
import { json, raw, type RequestHandler } from 'express';
import { MEDIA_BODY_LIMIT, MEDIA_TYPES } from './settings/profile-media.service';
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

/**
 * Express adds its own weak ETag (`W/"…"`) to every JSON body by default. The API's only ETags are the explicit
 * family ones (FamilyEtagInterceptor, docs/FAMILY_API.md "Caching"): a `no-store` response such as
 * GET /family/exam-lan/credentials, and every PUT/POST/DELETE, must carry none.
 */
export function applyHttpDefaults(app: INestApplication): void {
  (app.getHttpAdapter().getInstance() as { set(k: string, v: unknown): void }).set('etag', false);
}

/** POST /sync/commands carries up to 100 commands; everything else keeps the default 100 KB JSON limit (but see /profile/media). */
export const SYNC_COMMANDS_BODY_LIMIT = '512kb';

/**
 * Call before app.init(). Registers a larger JSON parser for /sync/commands only;
 * Nest's default parsers (registered at init, after this) skip bodies already read.
 * The wrapper has its own name because Nest skips its default `jsonParser` when it
 * finds a middleware of that name already mounted.
 */
export function applyBodyParsers(app: INestApplication): void {
  const parse = json({ limit: SYNC_COMMANDS_BODY_LIMIT });
  const syncCommandsBodyParser: RequestHandler = (req, res, next) => parse(req, res, next);
  app.use('/sync/commands', syncCommandsBodyParser);
  // The Paymob webhook is verified over the payload: keep the exact bytes on req.rawBody.
  const webhookParse = json({
    limit: '256kb',
    verify: (req, _res, buf) => {
      (req as unknown as { rawBody?: string }).rawBody = buf.toString('utf8');
    },
  });
  const paymobWebhookBodyParser: RequestHandler = (req, res, next) => webhookParse(req, res, next);
  app.use('/billing/paymob/webhook', paymobWebhookBodyParser);
  // Teacher logo/cover uploads: the raw image bytes (sniffed in ProfileMediaService). Other
  // Content-Types are left unparsed here and rejected there as 415.
  app.use('/profile/media', raw({ type: [...MEDIA_TYPES], limit: MEDIA_BODY_LIMIT }));
}
