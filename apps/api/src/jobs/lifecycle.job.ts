import { Inject, Injectable, Logger, Optional } from '@nestjs/common';
import { BILLING_STORE, type BillingStore } from '../billing/billing.store';
import { LIFECYCLE_STORE, type LifecycleCandidate, type LifecycleStore } from '../billing/lifecycle/lifecycle.store';
import { missingStepLabel, renderNudge, type NudgeKind } from '../billing/lifecycle/templates';
import { OnboardingService } from '../billing/onboarding.service';
import { DEFAULT_PUBLIC_BASE_URL, ReferralService } from '../billing/referral.service';
import { cairoDay, cairoDaysBetween, daysLeftUntil } from '../billing/subscription-machine';
import { ENV, type Env } from '../config/env.module';
import { EMAIL_SENDER, type EmailSender } from '../email/email-sender';
import { teacherRef } from '../notifications/copy';
import { NotificationService } from '../notifications/notification.service';

export interface LifecycleResult { sent: number; skipped: number; failed: string[] }

/**
 * Nudges whose moment Task 6's BillingJob already emails (renewal reminder at expiry-3, payment failed on
 * day 0 and 3, last day on day 5). BillingJob is the single source for those: LifecycleJob never produces
 * them, so a past_due tenant gets exactly one email per dunning day. Their templates stay in renderNudge for
 * a future consolidation. `trial_expired` is NOT here: BillingJob suspends a lapsed trial without any email.
 */
export const DUNNING_OWNED_KINDS: readonly NudgeKind[] = ['renewal_m3', 'past_due_d0', 'past_due_d3', 'past_due_d5'];

/** Kinds that carry the referral offer and link. */
const REFERRAL_KINDS: readonly NudgeKind[] = ['trial_d25', 'winback_d7', 'winback_d30'];

export interface Due { kind: NudgeKind; periodKey: string; daysLeft?: number }

/**
 * Which nudge (if any) is due for a trial or suspended tenant today (Cairo calendar days). Pure. The length of a trial
 * is the admin's choice (7 days or more), so the ones about its end come first when a short trial puts two on one day.
 */
export function nudgesFor(c: LifecycleCandidate, now: Date): Due[] {
  if (c.status === 'trial' && c.trialEndsAt) {
    const left = daysLeftUntil(now, c.trialEndsAt);
    const dayIndex = cairoDaysBetween(c.startedAt, now);
    const key = c.subscriptionId;
    // The last day itself is quiet: he was told yesterday, and hears tomorrow that it ended.
    if (left === 0) return [];
    if (left === 1) return [{ kind: 'trial_d29', periodKey: key, daysLeft: 1 }];
    if (left === 5) return [{ kind: 'trial_d25', periodKey: key, daysLeft: 5 }];
    if (dayIndex === 1) return [{ kind: 'trial_d1', periodKey: key, daysLeft: left }];
    if (dayIndex === 7) return [{ kind: 'trial_d7', periodKey: key, daysLeft: left }];
    return [];
  }
  if (c.status === 'suspended' && c.suspendedAt) {
    const since = cairoDaysBetween(c.suspendedAt, now);
    // A lapsed trial (never paid) gets the "data is safe" notice, within 3 days of the suspension.
    if (!c.hasPaid && !c.currentPeriodEnd && c.trialEndsAt && since >= 0 && since <= 3) return [{ kind: 'trial_expired', periodKey: c.subscriptionId }];
    const key = cairoDay(c.suspendedAt);
    if (since === 7) return [{ kind: 'winback_d7', periodKey: key }];
    if (since === 30) return [{ kind: 'winback_d30', periodKey: key }];
  }
  return [];
}

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

/**
 * Daily lifecycle nudges (trial, expiry, win-back) by email to the owner plus an in-app staff alert
 * (`billing_notice`). Deduped on lifecycle_events (tenant, kind, period): the claim row and the alert commit
 * in one transaction, the email follows. lifecycle_events is append-only, so a failed email is reported in
 * `failed[]` and not retried (the in-app alert already exists). Runs after BillingJob in the same scheduler tick.
 */
@Injectable()
export class LifecycleJob {
  private readonly log = new Logger('LifecycleJob');

  constructor(
    @Inject(BILLING_STORE) private readonly billing: BillingStore,
    @Inject(LIFECYCLE_STORE) private readonly store: LifecycleStore,
    private readonly notifications: NotificationService,
    private readonly onboarding: OnboardingService,
    @Inject(EMAIL_SENDER) private readonly email: EmailSender,
    @Optional() private readonly referral?: ReferralService,
    @Optional() @Inject(ENV) private readonly env?: Env,
  ) {}

  private baseUrl(): string {
    return (this.env?.PUBLIC_BASE_URL ?? DEFAULT_PUBLIC_BASE_URL).replace(/\/+$/, '');
  }

  async runOnce(now: Date): Promise<LifecycleResult> {
    const res: LifecycleResult = { sent: 0, skipped: 0, failed: [] };
    const cands = await this.billing.platform((trx) => this.store.listCandidates(trx));
    for (const c of cands) {
      for (const due of nudgesFor(c, now)) {
        try {
          await this.sendOne(c, due, now, res);
        } catch (e) {
          res.failed.push(`${c.tenantId}: ${e instanceof Error ? e.message : 'error'}`);
          this.log.error(`lifecycle ${due.kind} failed for tenant ${c.tenantId}: ${e instanceof Error ? e.message : 'error'}`);
        }
      }
    }
    return res;
  }

  private async sendOne(c: LifecycleCandidate, due: Due, now: Date, res: LifecycleResult): Promise<void> {
    const { tenantId } = c;
    // Cheap pre-check so hourly ticks do not redo the reads; the claim below is the atomic gate.
    if (await this.billing.platform((trx) => this.store.wasSent(trx, tenantId, due.kind, due.periodKey))) {
      res.skipped++;
      return;
    }
    let referralLink: string | undefined;
    if (REFERRAL_KINDS.includes(due.kind) && this.referral) {
      try {
        referralLink = (await this.referral.summary(tenantId)).link ?? undefined;
      } catch {
        referralLink = undefined; // the nudge is still useful without the link
      }
    }

    const nudge = await this.billing.forTenant(tenantId, async (trx) => {
      let milestonesDone: number | undefined;
      let missingStep: string | undefined;
      if (due.kind === 'trial_d7') {
        const list = await this.onboarding.checklist(trx, tenantId);
        milestonesDone = list.filter((i) => i.reachedAt).length;
        if (milestonesDone >= list.length) return null; // fully onboarded: nothing to nudge (not claimed)
        missingStep = missingStepLabel(list.find((i) => !i.reachedAt)?.key);
      }
      if (!(await this.store.claim(trx, tenantId, due.kind, due.periodKey, now))) return 'dup' as const;
      const voice = await this.notifications.voice(trx);
      const n = renderNudge(due.kind, { honorific: teacherRef(voice), gender: voice.gender === 'female' ? 'f' : 'm', daysLeft: due.daysLeft, planName: c.planName, milestonesDone, missingStep, plansUrl: `${this.baseUrl()}/pricing`, referralLink });
      await this.notifications.enqueue(trx, tenantId, { recipient: 'staff', kind: 'billing_notice', rendered: { title: n.title, body: n.body, containsMoney: false }, dedupeKey: `lifecycle|${due.kind}|${due.periodKey}` }, now, voice);
      return n;
    });
    if (nudge === null || nudge === 'dup') {
      res.skipped++;
      return;
    }

    const to = await this.billing.platform((trx) => this.billing.ownerEmail(trx, tenantId));
    if (to) {
      try {
        await this.email.send({ to, subject: nudge.subject, text: nudge.body, html: `<div dir="rtl" style="font-family:sans-serif">${nudge.body.split('\n').map((l) => `<p>${esc(l)}</p>`).join('')}</div>` });
      } catch (e) {
        res.failed.push(`${tenantId}: email ${due.kind}: ${e instanceof Error ? e.message : 'error'}`);
        return;
      }
    }
    res.sent++;
  }
}
