import { Body, Controller, Get, HttpCode, Inject, Param, Post, Req } from '@nestjs/common';
import { Kysely } from 'kysely';
import { z } from 'zod';
import { Public } from '../auth/public.decorator';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { ParseUuidOr404Pipe } from '../common/uuid';
import { parseBody } from '../common/validate';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { withTenant } from '../tenancy/with-tenant';
import { ConsentService } from './consent.service';
import { guardianName } from './guardian-name';

const recordBody = z.object({ decision: z.enum(['given', 'withdrawn']), guardianName: guardianName.nullish() }).strict();

/** The teacher's side of the guardian's consent: where a student stands, the signed papers, and who is still missing. */
@Controller()
export class ConsentController {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly consent: ConsentService,
  ) {}

  @Get('students/:id/consent')
  @RequirePermission(Permission.ViewStudents)
  show(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Student')) id: string) {
    return withTenant(this.db, req.user.tid, async (trx) => {
      await this.requireStudent(trx, id);
      const rules = await this.consent.rules(trx);
      return { asked: rules.asked, ...(await this.consent.stateOf(trx, id, rules)) };
    });
  }

  @Post('students/:id/consent')
  @HttpCode(200)
  @RequirePermission(Permission.EditStudents)
  record(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Student')) id: string, @Body() body: unknown) {
    const b = parseBody(recordBody, body);
    return withTenant(this.db, req.user.tid, async (trx) => {
      await this.requireStudent(trx, id);
      const state = await this.consent.recordPaper(trx, {
        tenantId: req.user.tid,
        studentId: id,
        decision: b.decision,
        guardianName: b.guardianName ?? null,
        staffId: req.user.sub,
      });
      return { asked: (await this.consent.rules(trx)).asked, ...state };
    });
  }

  @Get('consents/missing')
  @RequirePermission(Permission.ViewStudents)
  missing(@Req() req: { user: AccessClaims }) {
    return withTenant(this.db, req.user.tid, (trx) => this.consent.missing(trx));
  }

  private async requireStudent(trx: Parameters<ConsentService['rules']>[0], id: string): Promise<void> {
    const s = await trx.selectFrom('students').select('id').where('id', '=', id).where('deleted_at', 'is', null).executeTakeFirst();
    if (!s) throw apiError(404, 'not_found', 'Student not found');
  }
}

/** What is asked, for a sheet of paper to sign: mudarris.online/consent prints it. 404 while nobody is asked. */
@Controller('public/consent')
export class PublicConsentController {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly consent: ConsentService,
  ) {}

  @Get()
  @Public()
  async show() {
    const { asked, version, text } = await this.db.transaction().execute((trx) => this.consent.rules(trx));
    if (!asked) throw apiError(404, 'not_found', 'Not asked');
    return { version, text };
  }
}
