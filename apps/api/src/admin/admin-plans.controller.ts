import { Body, Controller, Get, HttpCode, Inject, Param, Post, Put, Req, UseGuards } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { z } from 'zod';
import { Public } from '../auth/public.decorator';
import { paymentsClosed } from '../billing/closed.gateway';
import { PAYMENT_GATEWAY, type PaymentGateway } from '../billing/payment-gateway';
import { PLAN_CODE_RE } from '../billing/plans';
import { apiError } from '../common/api-error';
import { stripBidiControls } from '../common/text';
import { parseBody } from '../common/validate';
import { AdminAnyGuard } from './admin-any.guard';
import type { AdminRequest } from './admin-jwt.guard';
import { AdminPlansService } from './admin-plans.service';

const reason = z.string().trim().min(1).max(500);
/** Teachers read it on a price card and in an e-mail: one line, no direction tricks. */
const line = (min: number, max: number) => z.string().transform((v) => stripBidiControls(v).replace(/\s+/g, ' ').trim()).pipe(z.string().min(min).max(max));
/** "199" or "199.50", stored with two decimals. */
const egp = z.string().regex(/^\d{1,6}(\.\d{1,2})?$/, 'must be an amount like 199 or 199.50').transform((v) => Number(v).toFixed(2));

const planFields = {
  nameAr: line(2, 30),
  tagline: line(0, 120),
  priceMonthEgp: egp,
  priceYearEgp: egp,
  maxStudents: z.number().int().min(1).max(100_000).nullable(),
  maxAssistants: z.number().int().min(0).max(1000),
  recommended: z.boolean(),
  visible: z.boolean(),
};
const createBody = z.object({ ...planFields, reason }).strict();
const updateBody = z.object({ ...planFields, confirm: z.boolean().optional(), reason }).strict();
const settingsBody = z.object({ trialDays: z.number().int().min(7).max(90), trialPlanCode: z.string().regex(PLAN_CODE_RE), pricesPublic: z.boolean(), reason }).strict();

const actor = (req: AdminRequest): string | null => req.admin?.id ?? null;

/** Plans, the free trial and the website's price switch. Same callers and guards as AdminController. */
@Public()
@UseGuards(AdminAnyGuard)
@Throttle({ default: { limit: 60, ttl: 60_000 } })
@Controller('admin')
export class AdminPlansController {
  constructor(
    private readonly plans: AdminPlansService,
    @Inject(PAYMENT_GATEWAY) private readonly gateway: PaymentGateway,
  ) {}

  @Get('plans')
  list() {
    return this.plans.list();
  }

  @Post('plans')
  create(@Req() req: AdminRequest, @Body() body: unknown) {
    const { reason: why, ...plan } = parseBody(createBody, body);
    return this.plans.create(plan, why, actor(req));
  }

  @Put('plans/:code')
  @HttpCode(200)
  update(@Req() req: AdminRequest, @Param('code') code: string, @Body() body: unknown) {
    if (!PLAN_CODE_RE.test(code)) throw apiError(404, 'plan_not_found');
    const { reason: why, confirm, ...plan } = parseBody(updateBody, body);
    return this.plans.update(code, plan, { reason: why, confirm }, actor(req));
  }

  /** `paymentsOpen: false` while BILLING_GATEWAY=off: teachers cannot pay online and nothing expires by itself. */
  @Get('billing/settings')
  async settings() {
    return { paymentsOpen: !paymentsClosed(this.gateway), ...(await this.plans.settings()) };
  }

  @Put('billing/settings')
  @HttpCode(200)
  updateSettings(@Req() req: AdminRequest, @Body() body: unknown) {
    const { reason: why, ...settings } = parseBody(settingsBody, body);
    return this.plans.updateSettings(settings, why, actor(req));
  }
}
