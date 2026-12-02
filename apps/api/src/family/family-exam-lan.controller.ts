import { randomBytes } from 'node:crypto';
import { Controller, Get, Header, Query, Req, UseGuards } from '@nestjs/common';
import { SkipThrottle } from '@nestjs/throttler';
import { z } from 'zod';
import { parseBody } from '../common/validate';
import { signLanProof, signLanTicket } from '../exams/lan-proof';
import { LanSecretService } from '../exams/lan-secret.service';
import { FamilyAuthenticated } from './family-auth.decorator';
import type { FamilyContext } from './family-auth.guard';
import { FamilyLanCredentialsThrottleGuard } from './family-lan-credentials.throttle';
import { FamilyReadThrottleGuard } from './family-read.throttle';

/** Pre-signed challenges handed out per live secret version. */
export const LAN_CHALLENGES_PER_VERSION = 10;

/**
 * LAN exam credentials for the authenticated family device's own student (both scopes). Tickets are per-student
 * derived KEYS for the challenge-response login; they are delivered over HTTPS only and must never be sent to the
 * LAN server. The raw tenant secret is never returned. No ETag: fresh nonces every call.
 */
// Decorators apply bottom-up: @FamilyAuthenticated (auth guard) is registered before the throttle guard.
@Controller('family')
@UseGuards(FamilyReadThrottleGuard, FamilyLanCredentialsThrottleGuard)
@SkipThrottle()
@FamilyAuthenticated()
export class FamilyExamLanController {
  constructor(private readonly lan: LanSecretService) {}

  @Get('exam-lan/credentials')
  @Header('Cache-Control', 'no-store')
  async credentials(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    parseBody(z.object({}).strict(), query);
    const { tenantId, studentId } = req.family;
    const live = await this.lan.liveSecrets(tenantId);
    return {
      tenantId,
      studentId,
      tickets: live.map((s) => ({ version: s.version, ticket: signLanTicket(s.secretB64url, s.version, studentId) })),
      challenges: live.flatMap((s) =>
        Array.from({ length: LAN_CHALLENGES_PER_VERSION }, () => {
          const nonce = randomBytes(16).toString('base64url');
          return { version: s.version, nonce, proof: signLanProof(s.secretB64url, s.version, nonce) };
        }),
      ),
    };
  }
}
