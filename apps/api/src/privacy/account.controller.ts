import { Body, Controller, Delete, Get, Header, HttpCode, Inject, Post, Req, StreamableFile, UseGuards } from '@nestjs/common';
import { Kysely } from 'kysely';
import { z } from 'zod';
import { AuditService } from '../audit/audit.service';
import { ChangePasswordThrottleGuard } from '../auth/change-password-throttle.guard';
import { verifyPassword } from '../auth/passwords';
import type { AccessClaims } from '../auth/tokens';
import { requireOwner } from '../billing/owner';
import { apiError } from '../common/api-error';
import { parseBody } from '../common/validate';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';
import { withTenant } from '../tenancy/with-tenant';
import { exportTenant } from './tenant-export';

const requestBody = z.object({ password: z.string().min(1).max(200) }).strict();
const HOUR_MS = 3_600_000;

/** What a teacher may ask about his own data: a copy of all of it, and to be erased. */
@Controller('account')
export class AccountController {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly audit: AuditService,
    private readonly limiter: RateLimiter,
  ) {}

  /** Everything he keeps here as one Excel file. Heavy to make, so a few an hour. */
  @Get('export')
  @RequirePermission(Permission.ManageBackup)
  @Header('Content-Type', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')
  @Header('Content-Disposition', 'attachment; filename="mudarris.xlsx"')
  @Header('Cache-Control', 'no-store')
  async export(@Req() req: { user: AccessClaims }): Promise<StreamableFile> {
    if (await this.limiter.hit(`export:tenant:${req.user.tid}`, 6, HOUR_MS)) throw rateLimited('Too many exports');
    // One moment of the database for all the sheets: an invoice never without the payment beside it.
    const file = await withTenant(this.db, req.user.tid, exportTenant, { isolation: 'repeatable read' });
    await this.record(req.user, 'account.exported');
    return new StreamableFile(file);
  }

  /** Whether he asked to be erased, and when. */
  @Get('erasure')
  async show(@Req() req: { user: AccessClaims }): Promise<{ requestedAt: string | null }> {
    requireOwner(req.user);
    const row = await withTenant(this.db, req.user.tid, (trx) =>
      trx
        .selectFrom('erasures')
        .select('requested_at')
        .where('owner_tenant_id', '=', req.user.tid)
        .where('student_id', 'is', null)
        .where('erased_at', 'is', null)
        .executeTakeFirst(),
    );
    return { requestedAt: row?.requested_at.toISOString() ?? null };
  }

  /**
   * Asks for the whole account to be erased. Nothing goes yet: whoever runs the platform sees the request in the admin panel
   * and erases on the server, because nothing brings it back. The password is asked for: a phone left open is not him.
   */
  @Post('erasure')
  @HttpCode(200)
  @UseGuards(ChangePasswordThrottleGuard)
  async request(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    requireOwner(req.user);
    const { password } = parseBody(requestBody, body);
    const user = await this.db.selectFrom('staff_users').select('password_hash').where('id', '=', req.user.sub).executeTakeFirst();
    if (!user || !(await verifyPassword(user.password_hash, password))) throw apiError(400, 'wrong_password', 'Password is incorrect');
    await withTenant(this.db, req.user.tid, async (trx) => {
      const made = await trx
        .insertInto('erasures')
        .values({ owner_tenant_id: req.user.tid })
        .onConflict((c) => c.doNothing())
        .returning('id')
        .executeTakeFirst();
      if (made) await this.record(req.user, 'account.erasure_requested', trx);
    });
    return this.show(req);
  }

  /** Changed his mind, while it still waits. */
  @Delete('erasure')
  @HttpCode(204)
  async withdraw(@Req() req: { user: AccessClaims }): Promise<void> {
    requireOwner(req.user);
    await withTenant(this.db, req.user.tid, async (trx) => {
      const gone = await trx
        .deleteFrom('erasures')
        .where('owner_tenant_id', '=', req.user.tid)
        .where('student_id', 'is', null)
        .where('erased_at', 'is', null)
        .executeTakeFirst();
      if (gone.numDeletedRows > 0n) await this.record(req.user, 'account.erasure_withdrawn', trx);
    });
  }

  private record(
    user: AccessClaims,
    action: 'account.exported' | 'account.erasure_requested' | 'account.erasure_withdrawn',
    trx?: Parameters<AuditService['record']>[0],
  ): Promise<void> {
    const event = { tenantId: user.tid, actorType: 'staff' as const, actorId: user.sub, action, entity: 'account', entityId: user.tid };
    return trx ? this.audit.record(trx, event) : withTenant(this.db, user.tid, (t) => this.audit.record(t, event));
  }
}
