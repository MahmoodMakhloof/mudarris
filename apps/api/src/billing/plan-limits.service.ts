import { HttpException, Inject, Injectable } from '@nestjs/common';
import { CommandRejection } from '../sync/commands/command.types';
import { PLAN_CATALOG, type PlanCatalog } from './plan-catalog';
import type { SubStatus } from './subscription-machine';
import { SubscriptionService, USAGE_COUNTER, type Trx, type UsageCounter } from './subscription.service';

export type LimitedResource = 'student' | 'assistant';

/**
 * A command is "offline" when its clientTs is more than this long before server time: the device queued it
 * while disconnected, so the create is accepted and flagged instead of dropped.
 */
export const OFFLINE_SKEW_MS = 60_000;

export const isOfflineCommand = (clientTs: Date, now: Date): boolean => now.getTime() - clientTs.getTime() > OFFLINE_SKEW_MS;

/**
 * Ceiling for accept-and-flag: clientTs is untrusted, so an offline create is only accepted while
 * used < limit + max(5, ceil(10% of limit)); past that it is refused even when it claims to be offline.
 */
export const offlineAllowance = (limit: number): number => Math.max(5, Math.ceil(limit * 0.1));

export type PlanLimitCode = 'plan_limit_reached' | 'subscription_suspended';

/** Domain refusal; commands map it to CommandRejection(code), REST to an HTTP 403 with this body. */
export class PlanLimitError extends Error {
  constructor(
    public readonly code: PlanLimitCode,
    public readonly resource: LimitedResource | 'group',
    public readonly limit: number | null,
    public readonly used: number | null,
  ) {
    super(code === 'plan_limit_reached' ? `Plan limit reached for ${resource} (${used}/${limit})` : 'Subscription is suspended');
    this.name = 'PlanLimitError';
  }

  /** Command-side refusal carrying resource/limit/used in `details`. */
  toRejection(): CommandRejection {
    return new CommandRejection(this.code, this.message, { resource: this.resource, limit: this.limit, used: this.used });
  }

  /** Structured REST error; `code` is the contract clients switch on. */
  toHttp(): HttpException {
    return new HttpException(
      {
        code: this.code,
        message: this.message,
        details: { resource: this.resource, limit: this.limit, used: this.used, upgrade_hint: 'upgrade_plan' },
      },
      403,
    );
  }
}

@Injectable()
export class PlanLimitsService {
  constructor(
    private readonly subs: SubscriptionService,
    @Inject(USAGE_COUNTER) private readonly counter: UsageCounter,
    @Inject(PLAN_CATALOG) private readonly plans: PlanCatalog,
  ) {}

  /** Active students and assistants (the same counter the billing summary uses). */
  usage(trx: Trx, tenantId: string): Promise<{ students: number; assistants: number }> {
    return this.counter.count(trx, tenantId);
  }

  /** The limits of the plan the tenant is on, as they are now. A trial is on the plan sign-up gave it (billing_settings). */
  async limitsFor(trx: Trx, tenantId: string): Promise<{ planName: string; maxStudents: number | null; maxAssistants: number; status: SubStatus }> {
    const s = await this.subs.getForTenant(trx, tenantId);
    const plan = await this.plans.get(trx, s.planCode);
    return { planName: plan.nameAr, maxStudents: plan.maxStudents, maxAssistants: plan.maxAssistants, status: s.status };
  }

  /**
   * Throws PlanLimitError when a create is not allowed. Suspended and cancelled refuse every creation (offline or not);
   * past the limit refuses online creates but, with `offline`, resolves `{ overLimit: true }` (up to limit + offlineAllowance)
   * so the caller accepts and flags the row. Groups are only gated by suspension.
   */
  async assertCanCreate(trx: Trx, tenantId: string, resource: LimitedResource | 'group', opts: { offline?: boolean } = {}): Promise<{ overLimit: boolean }> {
    const l = await this.limitsFor(trx, tenantId);
    // 'cancelled' (period ended after the owner cancelled) is read-only for creation exactly like 'suspended';
    // the same code keeps clients unchanged. Payments, attendance, homework and exam results are never gated.
    if (l.status === 'suspended' || l.status === 'cancelled') throw new PlanLimitError('subscription_suspended', resource, null, null);
    if (resource === 'group') return { overLimit: false };
    const limit = resource === 'student' ? l.maxStudents : l.maxAssistants;
    if (limit === null) return { overLimit: false };
    const u = await this.usage(trx, tenantId);
    const used = resource === 'student' ? u.students : u.assistants;
    if (used < limit) return { overLimit: false };
    if (opts.offline && used < limit + offlineAllowance(limit)) return { overLimit: true };
    throw new PlanLimitError('plan_limit_reached', resource, limit, used);
  }
}
