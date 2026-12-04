import { Controller, Get, Header, Query, Redirect, Req } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { z } from 'zod';
import { Public } from '../auth/public.decorator';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { parseBody } from '../common/validate';
import { AuthenticatedOnly } from '../permissions/require-permission.decorator';
import { ReferralService } from './referral.service';

const joinQuery = z.object({ ref: z.string().trim().max(40).optional() }).passthrough();

@Controller()
export class ReferralController {
  constructor(private readonly referral: ReferralService) {}

  /**
   * Marketing/share link target. Redirects to the signup page, carrying `ref` only when it resolves; an
   * unknown or malformed ref gets the same 302 without the param, so validity is never revealed by status.
   */
  @Public()
  @Throttle({ default: { limit: 30, ttl: 60_000 } })
  @Get('join')
  @Redirect(undefined, 302)
  @Header('Cache-Control', 'no-store')
  async join(@Query() query: unknown): Promise<{ url: string }> {
    const q = joinQuery.safeParse(query);
    return { url: await this.referral.joinRedirect(q.success ? q.data.ref : undefined) };
  }

  /** The owner's referral card: code, links, rewards and the 12-month cap. */
  @AuthenticatedOnly()
  @Get('billing/referral')
  summary(@Req() req: { user: AccessClaims }, @Query() query: unknown) {
    parseBody(z.object({}).strict(), query);
    if (req.user.role !== 'owner') throw apiError(403, 'forbidden');
    return this.referral.summary(req.user.tid);
  }
}
