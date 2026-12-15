import { Controller, Get, Param, Query, Req, Res } from '@nestjs/common';
import type { Response } from 'express';
import { Public } from '../auth/public.decorator';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';
import { ipBucket } from '../registrations/ip-bucket';
import { apiError } from '../common/api-error';
import { isMediaKind, ProfileMediaService } from '../settings/profile-media.service';
import { ProfileService } from '../settings/profile.service';
import { PublicPageService } from './public-page.service';

/** True when the request carries no X-Forwarded-For, i.e. it did not pass through Caddy (see `page`). */
export function isInternalWebTierRequest(req: { headers?: Record<string, unknown> }): boolean {
  return req.headers?.['x-forwarded-for'] === undefined;
}

/** Unauthenticated routes of the public web (mudarris.online). */
@Controller('public')
export class PublicPageController {
  constructor(
    private readonly profile: ProfileService,
    private readonly media: ProfileMediaService,
    private readonly limiter: RateLimiter,
    private readonly pages: PublicPageService,
  ) {}

  /**
   * `{pages:[{slug, updatedAt}]}`: listed teacher pages (slug set, not suspended), by slug, at most 50 000.
   * Served from a 10-minute in-memory copy; 10 calls per minute per client IP.
   */
  @Public()
  @Get('sitemap')
  async sitemap(@Req() req: { ip?: string }) {
    if (await this.limiter.hit(`sitemap:ip:${ipBucket(req.ip ?? 'unknown')}`, 10, 60_000))
      throw rateLimited('Too many sitemap requests from this address');
    return this.pages.sitemap();
  }

  /**
   * The public teacher page: `{kind:'page', ...}`, or `{kind:'moved', slug}` for an old slug. 300 calls per
   * minute per client IP (ISR fronts it, but the API is public). A slug failing the format is 404 before any DB read. Sub-paths
   * (`/registration-form`, `/registrations`, `/media/:kind`) are separate routes.
   */
  @Public()
  @Get('t/:slug')
  async page(@Param('slug') slug: string, @Req() req: { ip?: string; headers?: Record<string, unknown> }) {
    // INVARIANT (P5-INTERNAL): only Caddy publishes ports and it always sets X-Forwarded-For, so a request
    // WITHOUT that header came from inside the compose network (the web tier's SSR/ISR/og fetches, all
    // sharing one container IP) and is exempt from the per-IP limit. The API port must NEVER be published:
    // if it is, a client omitting X-Forwarded-For bypasses this limit.
    if (!isInternalWebTierRequest(req) && await this.limiter.hit(`pubpage:ip:${ipBucket(req.ip ?? 'unknown')}`, 300, 60_000))
      throw rateLimited('Too many page requests from this address');
    return this.pages.page(slug);
  }

  /** `{slug, available, reason}`; reason is null when available, else 'invalid' | 'reserved' | 'taken'. */
  @Public()
  @Get('slug-available')
  async slugAvailable(@Query('slug') slug: unknown, @Req() req: { ip?: string }) {
    if (await this.limiter.hit(`slugcheck:ip:${ipBucket(req.ip ?? 'unknown')}`, 30, 60_000))
      throw rateLimited('Too many address checks from this address');
    return this.profile.slugAvailability(slug);
  }

  /**
   * The teacher's logo or cover by current slug (an old slug is not followed). Served with nosniff
   * and a sandboxing CSP so stored bytes can never run as a document. `?v=` equal to the current
   * version (logoVersion/coverVersion) makes the response immutable; anything else caches 60 s.
   */
  @Public()
  @Get('t/:slug/media/:kind')
  async mediaFile(
    @Param('slug') slug: string,
    @Param('kind') kind: string,
    @Query('v') v: unknown,
    @Req() req: { ip?: string },
    @Res() res: Response,
  ) {
    if (await this.limiter.hit(`pubmedia:ip:${ipBucket(req.ip ?? 'unknown')}`, 300, 60_000))
      throw rateLimited('Too many media requests from this address');
    const m = isMediaKind(kind) ? await this.media.readPublic(slug, kind) : null;
    if (!m) throw apiError(404, 'not_found', 'Not found');
    res.set({
      'Content-Type': m.contentType,
      'Content-Length': String(m.body.length),
      'X-Content-Type-Options': 'nosniff',
      'Content-Security-Policy': "default-src 'none'; sandbox",
      'Cross-Origin-Resource-Policy': 'cross-origin',
      'Cache-Control': v === m.version ? 'public, max-age=31536000, immutable' : 'public, max-age=60',
    });
    res.status(200).end(m.body);
  }
}
