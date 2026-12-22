import { Body, Controller, Get, HttpCode, Inject, Param, Post, Query, Req, UseGuards } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { z } from 'zod';
import { Public } from '../auth/public.decorator';
import { apiError } from '../common/api-error';
import { isUuid } from '../common/uuid';
import { parseBody } from '../common/validate';
import { paymentsClosed } from '../billing/closed.gateway';
import { PAYMENT_GATEWAY, type PaymentGateway } from '../billing/payment-gateway';
import { PLAN_CODES, type PlanCode } from '../billing/plans';
import { AdminAnyGuard } from './admin-any.guard';
import type { AdminRequest } from './admin-jwt.guard';
import { AdminMetricsService } from './admin-metrics.service';
import { ADMIN_READ_REPO, type AdminReadRepo } from './admin.read';
import { AdminService } from './admin.service';

const reason = z.string().trim().min(1).max(500);
const dateParam = z.string().refine((v) => !Number.isNaN(Date.parse(v)), 'must be a date').transform((v) => new Date(v));
const page = (max: number, def: number) => z.coerce.number().int().min(1).max(max).default(def);

const tenantsQuery = z.object({
  plan: z.enum(['basic', 'pro', 'center']).optional(),
  state: z.enum(['trial', 'active', 'past_due', 'suspended', 'cancelled']).optional(),
  q: z.string().trim().min(1).max(100).optional(),
  limit: page(200, 50),
  offset: z.coerce.number().int().min(0).default(0),
}).strict();
const rangeQuery = z.object({ from: dateParam.optional(), to: dateParam.optional() }).strict()
  .refine((q) => !q.from || !q.to || q.from < q.to, { message: 'from must be before to' });
const referralsQuery = z.object({ status: z.enum(['pending', 'granted', 'held_fraud', 'capped']).optional(), limit: page(500, 200) }).strict();
const paymentsQuery = z.object({
  status: z.enum(['pending', 'success', 'failed', 'refunded']).optional(),
  tenantId: z.string().refine(isUuid, 'must be a uuid').optional(),
  limit: page(500, 100),
}).strict();

const dueQuery = z.object({ days: z.coerce.number().int().min(0).max(60).default(7) }).strict();

const reasonOnly = z.object({ reason }).strict();
const extendBody = z.object({ days: z.number().int().min(1).max(90), reason }).strict();
const grantBody = z.object({ months: z.number().int().min(1).max(24), reason }).strict();
const recordBody = z.object({
  paymentId: z.string().refine(isUuid, 'must be a uuid').transform((v) => v.toLowerCase()),
  planCode: z.enum(PLAN_CODES as [PlanCode, ...PlanCode[]]),
  interval: z.enum(['month', 'year']),
  method: z.enum(['cash', 'bank_transfer', 'instapay', 'wallet']),
  reason,
}).strict();
const resolveBody = z.object({ decision: z.enum(['grant', 'reject']), reason }).strict();
const reconcileBody = z.object({ resolution: z.enum(['failed', 'success']).optional(), reason }).strict();

/** The signed-in admin, or null for a caller holding the shared ADMIN_API_TOKEN. */
const actor = (req: AdminRequest): string | null => req.admin?.id ?? null;

/**
 * Billing admin: subscriptions, payments, revenue and referral rewards, used by the admin pages and by scripts.
 * `@Public()` only skips the staff JWT/permission guards; AdminAnyGuard then requires a signed-in admin's access
 * token or the shared ADMIN_API_TOKEN. Throttled per IP, which also slows token guessing. Reads never expose card
 * tokens, payment `raw` or event payloads.
 */
@Public()
@UseGuards(AdminAnyGuard)
@Throttle({ default: { limit: 60, ttl: 60_000 } })
@Controller('admin')
export class AdminController {
  constructor(
    private readonly admin: AdminService,
    private readonly metrics: AdminMetricsService,
    @Inject(ADMIN_READ_REPO) private readonly read: AdminReadRepo,
    @Inject(PAYMENT_GATEWAY) private readonly gateway: PaymentGateway,
  ) {}

  /** `paymentsOpen: false` while BILLING_GATEWAY=off: teachers cannot pay online and nothing expires by itself. */
  @Get('billing/settings')
  settings() {
    return { paymentsOpen: !paymentsClosed(this.gateway) };
  }

  /** Trials and paid periods that ended or end within `days`, soonest first: who to call and collect from. */
  @Get('billing/due')
  async due(@Query() query: unknown) {
    return { due: await this.read.listDue(parseBody(dueQuery, query).days) };
  }

  @Get('billing/tenants')
  async tenants(@Query() query: unknown) {
    return { tenants: await this.read.listTenants(parseBody(tenantsQuery, query)) };
  }

  @Get('billing/tenants/:id')
  async tenant(@Param('id') id: string) {
    if (!isUuid(id)) throw apiError(404, 'tenant_not_found');
    const t = await this.read.tenantDetail(id);
    if (!t) throw apiError(404, 'tenant_not_found');
    return t;
  }

  @Post('tenants/:id/suspend')
  @HttpCode(200)
  suspend(@Req() req: AdminRequest, @Param('id') id: string, @Body() body: unknown) {
    return this.admin.suspend(id, parseBody(reasonOnly, body).reason, actor(req));
  }

  @Post('tenants/:id/restore')
  @HttpCode(200)
  restore(@Req() req: AdminRequest, @Param('id') id: string, @Body() body: unknown) {
    return this.admin.restore(id, parseBody(reasonOnly, body).reason, actor(req));
  }

  @Post('tenants/:id/extend-trial')
  @HttpCode(200)
  extendTrial(@Req() req: AdminRequest, @Param('id') id: string, @Body() body: unknown) {
    const b = parseBody(extendBody, body);
    return this.admin.extendTrial(id, b.days, b.reason, actor(req));
  }

  @Post('tenants/:id/grant-months')
  @HttpCode(200)
  grantMonths(@Req() req: AdminRequest, @Param('id') id: string, @Body() body: unknown) {
    const b = parseBody(grantBody, body);
    return this.admin.grantMonths(id, b.months, b.reason, actor(req));
  }

  @Post('tenants/:id/record-payment')
  @HttpCode(200)
  recordPayment(@Req() req: AdminRequest, @Param('id') id: string, @Body() body: unknown) {
    return this.admin.recordPayment(id, parseBody(recordBody, body), actor(req));
  }

  @Get('metrics/mrr')
  mrr(@Query() query: unknown) {
    return this.metrics.mrr(parseBody(rangeQuery, query));
  }

  @Get('metrics/funnel')
  funnel(@Query() query: unknown) {
    return this.metrics.funnel(parseBody(rangeQuery, query));
  }

  @Get('referrals')
  async referrals(@Query() query: unknown) {
    return { referrals: await this.read.listReferrals(parseBody(referralsQuery, query)) };
  }

  @Post('referrals/:id/resolve')
  @HttpCode(200)
  resolve(@Req() req: AdminRequest, @Param('id') id: string, @Body() body: unknown) {
    const b = parseBody(resolveBody, body);
    return this.admin.resolveReferral(id, b.decision, b.reason, actor(req));
  }

  @Get('billing/payments')
  async payments(@Query() query: unknown) {
    return { payments: await this.read.listPayments(parseBody(paymentsQuery, query)) };
  }

  @Post('billing/payments/:id/reconcile')
  @HttpCode(200)
  reconcile(@Req() req: AdminRequest, @Param('id') id: string, @Body() body: unknown) {
    return this.admin.reconcile(id, parseBody(reconcileBody, body), actor(req));
  }
}
