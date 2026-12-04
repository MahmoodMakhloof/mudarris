import { HttpException, Inject, Injectable } from '@nestjs/common';
import { CommandRejection } from '../sync/commands/command.types';
import { PLANS, type PlanCode } from './plans';
import type { SubStatus } from './subscription-machine';
import { SubscriptionService, USAGE_COUNTER, type Trx, type UsageCounter } from './subscription.service';

export type LimitedResource = 'student' | 'assistant';

/**
 * A command is "offline" when its clientTs is more than this long before server time: the device queued it
 * while disconnected, so the create is accepted and flagged instead of dropped.
 */
export const OFFLINE_SKEW_MS = 60_000;

export const isOfflineCommand = (clientTs: Date, now: Date): boolean => now.getTime() - clientTs.getTime() > OFFLINE_SKEW_MS;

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
  ) {}

  /** Active students and assistants (the same counter the billing summary uses). */
  usage(trx: Trx, tenantId: string): Promise<{ students: number; assistants: number }> {
    return this.counter.count(trx, tenantId);
  }

  /** Trial uses Pro limits regardless of the stored plan. */
  async limitsFor(trx: Trx, tenantId: string): Promise<{ maxStudents: number | null; maxAssistants: number; status: SubStatus }> {
    const s = await this.subs.getForTenant(trx, tenantId);
    const code: PlanCode = s.status === 'trial' ? 'pro' : s.planCode;
    return { maxStudents: PLANS[code].maxStudents, maxAssistants: PLANS[code].maxAssistants, status: s.status };
  }

  /**
   * Throws PlanLimitError when a create is not allowed. Suspended refuses every creation (offline or not);
   * past the limit refuses online creates but, with `offline`, resolves `{ overLimit: true }` so the caller
   * accepts and flags the row. Groups are only gated by suspension.
   */
  async assertCanCreate(trx: Trx, tenantId: string, resource: LimitedResource | 'group', opts: { offline?: boolean } = {}): Promise<{ overLimit: boolean }> {
    const l = await this.limitsFor(trx, tenantId);
    if (l.status === 'suspended') throw new PlanLimitError('subscription_suspended', resource, null, null);
    if (resource === 'group') return { overLimit: false };
    const limit = resource === 'student' ? l.maxStudents : l.maxAssistants;
    if (limit === null) return { overLimit: false };
    const u = await this.usage(trx, tenantId);
    const used = resource === 'student' ? u.students : u.assistants;
    if (used < limit) return { overLimit: false };
    if (opts.offline) return { overLimit: true };
    throw new PlanLimitError('plan_limit_reached', resource, limit, used);
  }
}
