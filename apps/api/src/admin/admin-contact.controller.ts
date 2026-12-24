import { Body, Controller, Get, HttpCode, Inject, Put, Req, UseGuards } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { z } from 'zod';
import { AuditService } from '../audit/audit.service';
import { Public } from '../auth/public.decorator';
import { BILLING_STORE, type BillingStore } from '../billing/billing.store';
import type { Trx } from '../billing/subscription.service';
import { parseBody } from '../common/validate';
import { waNumber } from '../common/wa-number';
import { AdminAnyGuard } from './admin-any.guard';
import type { AdminRequest } from './admin-jwt.guard';

const whatsapp = z.string().max(40).transform((v, ctx) => {
  if (v.trim() === '') return null;
  const n = waNumber(v);
  if (!n) ctx.addIssue({ code: 'custom', message: 'must be an Egyptian mobile, or a number with its country code' });
  return n;
});
const body = z.object({ whatsapp, email: z.string().trim().toLowerCase().max(254).pipe(z.email()) }).strict();

/** «بيانات التواصل» (/admin/contact): the only writer of `contact_settings` (0045). Same callers and guards as AdminPlansController. */
@Public()
@UseGuards(AdminAnyGuard)
@Throttle({ default: { limit: 60, ttl: 60_000 } })
@Controller('admin/contact')
export class AdminContactController {
  constructor(
    @Inject(BILLING_STORE) private readonly store: BillingStore,
    private readonly audit: AuditService,
  ) {}

  @Get()
  show() {
    return this.store.platform((trx) => this.view(trx));
  }

  @Put()
  @HttpCode(200)
  save(@Req() req: AdminRequest, @Body() raw: unknown) {
    const next = parseBody(body, raw);
    return this.store.platform(async (trx) => {
      const before = await trx.selectFrom('contact_settings').select(['whatsapp', 'email']).forUpdate().executeTakeFirstOrThrow();
      if (before.whatsapp !== next.whatsapp || before.email !== next.email) {
        await trx.updateTable('contact_settings').set({ ...next, updated_at: new Date() }).execute();
        await this.audit.record(trx, { tenantId: null, actorType: 'admin', actorId: req.admin?.id ?? null, action: 'admin.contact_changed', entity: 'contact', data: next });
      }
      return this.view(trx);
    });
  }

  private view(trx: Trx) {
    return trx.selectFrom('contact_settings').select(['whatsapp', 'email']).executeTakeFirstOrThrow();
  }
}
