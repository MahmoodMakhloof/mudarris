import { Controller, Get, Query, Req } from '@nestjs/common';
import { Public } from '../auth/public.decorator';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';
import { ipBucket } from '../registrations/ip-bucket';
import { ProfileService } from '../settings/profile.service';

/** Unauthenticated routes of the public web (mudarris.online). */
@Controller('public')
export class PublicPageController {
  constructor(
    private readonly profile: ProfileService,
    private readonly limiter: RateLimiter,
  ) {}

  /** `{slug, available, reason}`; reason is null when available, else 'invalid' | 'reserved' | 'taken'. */
  @Public()
  @Get('slug-available')
  async slugAvailable(@Query('slug') slug: unknown, @Req() req: { ip?: string }) {
    if (await this.limiter.hit(`slugcheck:ip:${ipBucket(req.ip ?? 'unknown')}`, 30, 60_000))
      throw rateLimited('Too many address checks from this address');
    return this.profile.slugAvailability(slug);
  }
}
