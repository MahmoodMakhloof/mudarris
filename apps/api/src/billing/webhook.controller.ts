import { Controller, HttpCode, Post, Req } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { apiError } from '../common/api-error';
import { Public } from '../auth/public.decorator';
import { WebhookService } from './webhook.service';

type RawReq = { rawBody?: string; query: Record<string, unknown>; headers: Record<string, unknown> };

const strings = (o: Record<string, unknown>): Record<string, string> =>
  Object.fromEntries(Object.entries(o).filter((e): e is [string, string] => typeof e[1] === 'string'));

/**
 * Paymob callback. No JWT and no tenant header: authenticity is the HMAC, the tenant is our own payment row.
 * Always 200 once the signature verifies (even for unknown orders, so Paymob stops retrying); 401 on a bad HMAC.
 */
@Controller('billing/paymob')
export class WebhookController {
  constructor(private readonly webhook: WebhookService) {}

  @Public()
  @Throttle({ default: { limit: 120, ttl: 60_000 } })
  @Post('webhook')
  @HttpCode(200)
  async receive(@Req() req: RawReq) {
    if (typeof req.rawBody !== 'string') throw apiError(400, 'validation_failed', 'body');
    const r = await this.webhook.handle(req.rawBody, strings(req.query), strings(req.headers));
    if (r.reason === 'bad_signature') throw apiError(401, 'invalid_signature');
    return { status: r.status };
  }
}
