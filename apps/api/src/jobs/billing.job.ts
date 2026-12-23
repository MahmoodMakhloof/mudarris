import { Inject, Injectable, Logger, Optional } from '@nestjs/common';
import { BILLING_STORE, type BillingStore } from '../billing/billing.store';
import { BILLING_ENC_KEY_TOKEN } from '../billing/billing.tokens';
import { billingAlert, billingMail, type Mail } from '../billing/billing-copy';
import { decryptToken } from '../billing/card-crypto';
import { PAYMENT_GATEWAY, type ParsedTransactionWebhook, type PaymentGateway } from '../billing/payment-gateway';
import { PLAN_CATALOG, type PlanCatalog } from '../billing/plan-catalog';
import { exceedsLimits, priceOf, type BillingInterval, type PlanCode } from '../billing/plans';
import { toPiasters } from '../billing/piasters';
import { cairoDay, dueAction, type DunningAction, type SubState } from '../billing/subscription-machine';
import { SUBSCRIPTION_REPO, SubscriptionService, USAGE_COUNTER, type SubscriptionRepo, type Trx, type UsageCounter } from '../billing/subscription.service';
import { ReferralService } from '../billing/referral.service';
import { WebhookService } from '../billing/webhook.service';
import { newId } from '../common/ids';
import { EMAIL_SENDER, type EmailSender } from '../email/email-sender';
import type { Rendered } from '../notifications/copy';
import { NotificationService } from '../notifications/notification.service';

export interface BillingJobResult {
  trialsExpired: number;
  /** Day-0 renewal charge attempts. */
  charged: number;
  reminded: number;
  /** Day-3 and day-5 retry attempts. */
  retried: number;
  suspended: number;
  reconciled: number;
  /** Referral rewards finished by the retry scan (pending rows, or first payments the hook never rewarded). */
  referralsRetried: number;
  failed: string[];
}

/** Reconcile pending payments older than this through the gateway. */
export const RECONCILE_AFTER_MS = 30 * 60_000;
/** A pending payment with no checkout link and no provider order, older than this, was abandoned by a crash. */
export const ABANDONED_AFTER_MS = 2 * 60_000;
/** Pending payments older than this are no longer re-queried every tick. */
const RECONCILE_WINDOW_MS = 3 * 86_400_000;
const RECONCILE_BATCH = 200;

type Charge = { paymentId: string; amountEgp: string; cardToken: string; planCode: PlanCode; interval: BillingInterval };
/** What a tenant's renewal is for and what it costs. */
type Renewal = { planCode: PlanCode; planName: string; interval: BillingInterval; amountEgp: string };

/** What a tenant's transaction decided; side effects that must not run inside it (network, email) happen after. */
interface Outcome {
  action: DunningAction;
  state: SubState;
  charge?: Charge;
  /** The resolved renewal plan (what a charge or link is for). */
  plan?: Renewal;
  link?: { paymentId: string; plan: Renewal };
  notify?: { kind: 'reminder' | 'failed' | 'lastDay' | 'suspended'; autoCharge?: boolean; needLink: boolean; plan: Renewal; periodEnd?: Date };
  /** Period key of a newly recorded plan_change_dropped (alert once per period). */
  planChangeDropped?: string;
}

const periodKey = (s: SubState): string => s.currentPeriodEnd?.toISOString() ?? 'none';

const empty = (): BillingJobResult => ({ trialsExpired: 0, charged: 0, reminded: 0, retried: 0, suspended: 0, reconciled: 0, referralsRetried: 0, failed: [] });

/**
 * Hourly tick; every action is gated on the Cairo calendar day (dueAction) and claimed once per
 * (tenant, action, Cairo day) in billing_events, so repeated ticks never double-act. Each subscription is
 * handled on its own and an error in one goes to `failed[]` without stopping the batch. The gateway call
 * itself never runs inside a DB transaction.
 */
@Injectable()
export class BillingJob {
  private readonly log = new Logger('BillingJob');

  constructor(
    @Inject(BILLING_STORE) private readonly store: BillingStore,
    @Inject(PAYMENT_GATEWAY) private readonly gateway: PaymentGateway,
    @Inject(SUBSCRIPTION_REPO) private readonly repo: SubscriptionRepo,
    @Inject(USAGE_COUNTER) private readonly usage: UsageCounter,
    private readonly subs: SubscriptionService,
    private readonly webhook: WebhookService,
    private readonly notifications: NotificationService,
    @Inject(EMAIL_SENDER) private readonly email: EmailSender,
    @Inject(BILLING_ENC_KEY_TOKEN) private readonly encKey: Buffer | null,
    @Inject(PLAN_CATALOG) private readonly plans: PlanCatalog,
    @Optional() private readonly referral?: ReferralService,
  ) {}

  async runOnce(now: Date, opts: { dryRun?: boolean } = {}): Promise<BillingJobResult> {
    const dryRun = opts.dryRun === true;
    const res = empty();
    // Reconcile first: it may settle a payment that would otherwise be charged again.
    await this.reconcilePending(now, dryRun, res);
    // A reward failure never undoes a payment; its pending row is finished here.
    if (!dryRun && this.referral) {
      try {
        res.referralsRetried = await this.referral.retryPending();
      } catch (e) {
        res.failed.push(`referrals: ${e instanceof Error ? e.message : 'error'}`);
      }
    }
    const tenants = await this.store.platform((trx) => this.store.listDueTenants(trx, now));
    for (const tenantId of tenants) {
      try {
        await this.processTenant(tenantId, now, dryRun, res);
      } catch (e) {
        // Never include card data: only the error message of our own code / the DB.
        res.failed.push(`${tenantId}: ${e instanceof Error ? e.message : 'error'}`);
        this.log.error(`billing job failed for tenant ${tenantId}: ${e instanceof Error ? e.message : 'error'}`);
      }
    }
    return res;
  }

  /** Pending payments: abandoned checkouts fail after 2 min; older ones are re-queried through the gateway. */
  async reconcilePending(now: Date, dryRun = false, res: BillingJobResult = empty()): Promise<BillingJobResult> {
    const rows = await this.store.platform((trx) =>
      this.store.listPending(trx, { after: new Date(now.getTime() - RECONCILE_WINDOW_MS), before: new Date(now.getTime() - ABANDONED_AFTER_MS), limit: RECONCILE_BATCH, notCheckedSince: new Date(now.getTime() - 3_600_000) }),
    );
    for (const p of rows) {
      try {
        if (!p.checkoutUrl && !p.providerOrderId) {
          if (!dryRun) {
            // An abandoned renewal row must not leave an expired subscription 'active': it still progresses to past_due
            // (markRenewalFailed ignores a failure while paid time remains, e.g. an abandoned reminder link).
            await this.store.forTenant(p.tenantId, async (trx) => {
              await this.store.updatePayment(trx, p.id, { status: 'failed', error: 'checkout_abandoned' });
              if (p.kind === 'renewal') await this.subs.markRenewalFailed(trx, p.tenantId, now);
            });
          }
          res.reconciled++;
        } else if (p.createdAt.getTime() <= now.getTime() - RECONCILE_AFTER_MS) {
          if (dryRun) {
            res.reconciled++;
            continue;
          }
          const q = await this.gateway.queryPayment(p.id);
          if (!q) {
            await this.store.platform((trx) => this.store.insertEvent(trx, { tenantId: p.tenantId, type: 'reconcile_checked', payload: { paymentId: p.id, at: now.toISOString() } }));
            continue;
          }
          // The tenant and payment come from our own row, never from the gateway's answer.
          const r = await this.webhook.applyTransaction({ ...q, paymentId: p.id }, now);
          if (r.status === 'processed') res.reconciled++;
          else await this.store.platform((trx) => this.store.insertEvent(trx, { tenantId: p.tenantId, type: 'reconcile_checked', payload: { paymentId: p.id, at: now.toISOString() } }));
        }
      } catch (e) {
        res.failed.push(`payment ${p.id}: ${e instanceof Error ? e.message : 'error'}`);
      }
    }
    return res;
  }

  private async processTenant(tenantId: string, now: Date, dryRun: boolean, res: BillingJobResult): Promise<void> {
    const day = cairoDay(now);
    const out = await this.store.forTenant(tenantId, (trx) => this.decide(trx, tenantId, now, day, dryRun, res));
    if (!out || dryRun) return;

    let linkUrl: string | undefined;
    if (out.link) linkUrl = await this.openLink(tenantId, out.link.paymentId, out.link.plan);

    let failedCharge = false;
    // 'unknown' (timeout, 5xx, unparseable answer) leaves the payment pending for reconcile: no failure, no dunning mail.
    if (out.charge) failedCharge = (await this.charge(tenantId, out.charge, now)) === 'failed';

    if (out.planChangeDropped) await this.alert(tenantId, now, `plan_change_dropped|${out.planChangeDropped}`, billingAlert.planChangeDropped());

    const n = out.notify;
    if (!n && !failedCharge) return;
    // decide() always sets one of the two: a notification carries its plan, and so does a charge.
    const plan = (n?.plan ?? out.plan)!;
    if (failedCharge && out.action === 'charge') {
      // Day 0 of the grace period: tell the owner to update the payment method (with a fresh link when we can make one).
      const url = await this.tryLink(tenantId, plan);
      await this.notify(tenantId, now, `payment_failed|${day}`, billingMail.paymentFailed({ planName: plan.planName, checkoutUrl: url }), billingAlert.paymentFailed());
    } else if (failedCharge && out.action === 'retry') {
      // Spec 5.3: day 3 is retry + reminder.
      const url = await this.tryLink(tenantId, plan);
      await this.notify(tenantId, now, `retry_failed|${day}`, billingMail.paymentFailed({ planName: plan.planName, checkoutUrl: url }), billingAlert.paymentFailed());
    } else if (failedCharge && out.action === 'final_retry') {
      const url = await this.tryLink(tenantId, plan);
      await this.notify(tenantId, now, `last_day|${day}`, billingMail.lastDay({ planName: plan.planName, checkoutUrl: url }), billingAlert.lastDay());
    }
    if (!n) return;
    switch (n.kind) {
      case 'reminder':
        await this.notify(
          tenantId, now, `reminder|${day}`,
          billingMail.renewalReminder({ planName: plan.planName, periodEnd: cairoDay(n.periodEnd!), amountEgp: plan.amountEgp, autoCharge: n.autoCharge === true, checkoutUrl: linkUrl }),
          billingAlert.renewalReminder({ periodEnd: cairoDay(n.periodEnd!) }),
        );
        break;
      case 'failed':
        await this.notify(tenantId, now, `payment_failed|${day}`, billingMail.paymentFailed({ planName: plan.planName, checkoutUrl: await this.tryLink(tenantId, plan) }), billingAlert.paymentFailed());
        break;
      case 'lastDay':
        await this.notify(tenantId, now, `last_day|${day}`, billingMail.lastDay({ planName: plan.planName, checkoutUrl: await this.tryLink(tenantId, plan) }), billingAlert.lastDay());
        break;
      case 'suspended':
        await this.notify(tenantId, now, `suspended|${day}`, billingMail.suspended({ planName: plan.planName, checkoutUrl: await this.tryLink(tenantId, plan) }), billingAlert.suspended());
        break;
    }
  }

  /** The transactional part: decide, claim the day's action, write state and any pending payment rows. */
  private async decide(trx: Trx, tenantId: string, now: Date, day: string, dryRun: boolean, res: BillingJobResult): Promise<Outcome | null> {
    const state = await this.subs.getForTenant(trx, tenantId);
    const action = dueAction(state, now);
    if (action === 'none') return null;

    if (action === 'expire_trial') {
      // A trial that already has a payment is not ours to suspend.
      if (await this.store.hasSuccessfulPayment(trx, tenantId)) return null;
      res.trialsExpired++;
      if (!dryRun) await this.subs.suspend(trx, tenantId, 'trial_expired');
      return { action, state };
    }
    if (action === 'cancel') {
      if (!dryRun) await this.subs.cancel(trx, tenantId);
      return { action, state };
    }

    const card = await this.store.activeCard(trx, tenantId);
    const autoCharge = !!card && state.autoRenew;

    if (dryRun) {
      if (action === 'reminder') res.reminded++;
      else if (action === 'charge' && autoCharge) res.charged++;
      else if ((action === 'retry' || action === 'final_retry') && autoCharge) res.retried++;
      else if (action === 'suspend') res.suspended++;
      return null;
    }

    // One claim per (tenant, action, Cairo day): a second tick the same day finds it taken.
    const claimed = await this.store.insertEvent(trx, { tenantId, type: 'dunning_action', providerEventId: `dunning:${tenantId}:${action}:${day}`, payload: { action, day } });
    if (!claimed) return null;

    // The one place that decides what this renewal costs; links and token charges both use it.
    const { plan, dropped } = await this.renewalPlan(trx, tenantId, state);

    if (action === 'suspend') {
      await this.subs.suspend(trx, tenantId, 'grace_expired');
      res.suspended++;
      return { action, state, planChangeDropped: dropped, notify: { kind: 'suspended', needLink: true, plan } };
    }

    if (action === 'reminder') {
      res.reminded++;
      const out: Outcome = { action, state, planChangeDropped: dropped, notify: { kind: 'reminder', autoCharge, needLink: !autoCharge, plan, periodEnd: state.currentPeriodEnd! } };
      if (!autoCharge) out.link = await this.newPayment(trx, tenantId, plan);
      return out;
    }

    // charge | retry | final_retry
    if (!autoCharge) {
      // Wallet/InstaPay (or auto-renew off, or no card): nothing to charge by token.
      if (action === 'charge') {
        await this.subs.markRenewalFailed(trx, tenantId, now);
        return { action, state, planChangeDropped: dropped, notify: { kind: 'failed', needLink: true, plan } };
      }
      if (action === 'retry') return { action, state, planChangeDropped: dropped, notify: { kind: 'failed', needLink: true, plan } };
      return { action, state, planChangeDropped: dropped, notify: { kind: 'lastDay', needLink: true, plan } };
    }

    // Never charge twice for one period: an earlier token charge of unknown outcome blocks a new one until reconcile settles it.
    // The guard never ages out; past the reconcile window it becomes a daily 'charge_unresolved' alert for a human.
    const inFlight = await this.store.oldestInFlightCharge(trx, tenantId);
    if (inFlight) {
      const reason = now.getTime() - inFlight.getTime() > RECONCILE_WINDOW_MS ? 'charge_unresolved' : 'charge_in_flight';
      await this.store.insertEvent(trx, {
        tenantId, type: 'admin_alert', providerEventId: `admin_alert:${reason}:${tenantId}:${day}`,
        payload: { reason, action, day },
      });
      return null;
    }

    const paymentId = (await this.newPayment(trx, tenantId, plan)).paymentId;
    if (action === 'charge') res.charged++;
    else res.retried++;
    return {
      action, state, planChangeDropped: dropped, plan,
      charge: { paymentId, amountEgp: plan.amountEgp, cardToken: card!.token, planCode: plan.planCode, interval: plan.interval },
    };
  }

  /**
   * The renewal plan/interval and price, for token charges and for links alike: the scheduled downgrade
   * applies unless usage now exceeds the target plan, in which case the current plan renews and
   * `plan_change_dropped` is recorded once per period (`dropped` is the period key only when newly recorded).
   */
  private async renewalPlan(trx: Trx, tenantId: string, state: SubState): Promise<{ plan: Renewal; dropped?: string }> {
    const change = await this.repo.scheduledChange(trx, tenantId);
    if (!change || (change.planCode === state.planCode && change.interval === state.interval)) return { plan: await this.quote(trx, tenantId, state, state) };
    if (!exceedsLimits(await this.plans.get(trx, change.planCode), await this.usage.count(trx, tenantId))) return { plan: await this.quote(trx, tenantId, state, change) };
    const period = periodKey(state);
    const fresh = await this.store.insertEvent(trx, { tenantId, type: 'plan_change_dropped', providerEventId: `plan_change_dropped:${tenantId}:${period}`, payload: { reason: 'over_limit', period } });
    return { plan: await this.quote(trx, tenantId, state, state), dropped: fresh ? period : undefined };
  }

  /**
   * What the renewal costs. The first answer in a period (normally the reminder, 3 days ahead) is kept in billing_events
   * and stands for every link and charge of that renewal: when an admin changes the price meanwhile, nobody is charged
   * an amount other than the one we wrote to them. The new price applies from the next renewal.
   */
  private async quote(trx: Trx, tenantId: string, state: SubState, p: { planCode: PlanCode; interval: BillingInterval }): Promise<Renewal> {
    const plan = await this.plans.get(trx, p.planCode);
    const key = `renewal_quoted:${tenantId}:${periodKey(state)}:${p.planCode}:${p.interval}`;
    await this.store.insertEvent(trx, { tenantId, type: 'renewal_quoted', providerEventId: key, payload: { planCode: p.planCode, interval: p.interval, amountEgp: priceOf(plan, p.interval) } });
    const { amountEgp } = (await this.store.eventPayload(trx, key)) as { amountEgp: string };
    return { planCode: p.planCode, planName: plan.nameAr, interval: p.interval, amountEgp };
  }

  private async newPayment(trx: Trx, tenantId: string, plan: Renewal): Promise<{ paymentId: string; plan: Renewal }> {
    const subscriptionId = await this.store.subscriptionId(trx, tenantId);
    if (!subscriptionId) throw new Error('subscription_not_found');
    const paymentId = newId();
    await this.store.insertPayment(trx, { id: paymentId, tenantId, subscriptionId, kind: 'renewal', planCode: plan.planCode, interval: plan.interval, amountEgp: plan.amountEgp, checkoutUrl: null });
    return { paymentId, plan };
  }

  /** Hosted checkout for a payment row created in the transaction; undefined when the gateway refuses. */
  private async openLink(tenantId: string, paymentId: string, plan: Renewal): Promise<string | undefined> {
    try {
      const email = await this.store.platform((trx) => this.store.ownerEmail(trx, tenantId));
      if (!email) throw new Error('owner_email_missing');
      const i = await this.gateway.createIntention({ paymentId, tenantId, amountPiasters: toPiasters(plan.amountEgp), currency: 'EGP', planCode: plan.planCode, email, saveCard: true });
      await this.store.platform((trx) => this.store.updatePayment(trx, paymentId, { providerOrderId: i.providerOrderId, raw: { checkout_url: i.checkoutUrl } }));
      return i.checkoutUrl;
    } catch (e) {
      this.log.warn(`renewal checkout link failed for tenant ${tenantId}: ${e instanceof Error ? e.message : 'error'}`);
      await this.store.platform((trx) => this.store.updatePayment(trx, paymentId, { status: 'failed', error: 'gateway_error' }));
      return undefined;
    }
  }

  private async tryLink(tenantId: string, plan: Renewal): Promise<string | undefined> {
    try {
      const p = await this.store.forTenant(tenantId, (trx) => this.newPayment(trx, tenantId, plan));
      return await this.openLink(tenantId, p.paymentId, plan);
    } catch {
      return undefined;
    }
  }

  /**
   * Charges the stored token and feeds a definite answer through the webhook's application path.
   * 'unknown' leaves the row pending (the in-flight guard keeps blocking, reconcile resolves it); a setup
   * failure before the gateway call (no key, undecryptable token) counts as 'failed' so dunning still progresses.
   */
  private async charge(tenantId: string, c: Charge, now: Date): Promise<'success' | 'failed' | 'unknown'> {
    let cardToken: string;
    try {
      if (!this.encKey) throw new Error('billing_not_configured');
      cardToken = decryptToken(c.cardToken, this.encKey);
    } catch (e) {
      await this.chargeSetupFailed(tenantId, c, now, this.encKey ? 'card_undecryptable' : 'billing_not_configured', e);
      return 'failed';
    }
    // Marks the row as an in-flight charge (not an abandoned checkout); reconcile queries it if it stays pending.
    await this.store.platform((trx) => this.store.updatePayment(trx, c.paymentId, { providerOrderId: `charge:${c.paymentId}` }));
    const r = await this.gateway.chargeToken({ paymentId: c.paymentId, tenantId, amountPiasters: toPiasters(c.amountEgp), cardToken });
    if (r.status === 'unknown') {
      this.log.warn(`token charge outcome unknown for payment ${c.paymentId}; left pending for reconcile`);
      return 'unknown';
    }
    const w: ParsedTransactionWebhook = {
      kind: 'transaction',
      paymentId: c.paymentId,
      providerTxnId: r.providerTxnId ?? `charge-${c.paymentId}`,
      providerOrderId: `charge:${c.paymentId}`,
      success: r.status === 'success',
      amountPiasters: toPiasters(c.amountEgp),
      currency: 'EGP',
      method: 'card',
      cardToken: null,
      raw: { source: 'token_charge', ...(r.error ? { error: r.error } : {}) },
    };
    await this.webhook.applyTransaction(w, now);
    return w.success ? 'success' : 'failed';
  }

  /** The charge could not even be attempted: fail the row, start/continue the grace period, tell a human (no secrets in the log). */
  private async chargeSetupFailed(tenantId: string, c: Charge, now: Date, reason: 'card_undecryptable' | 'billing_not_configured', e: unknown): Promise<void> {
    this.log.error(`token charge not attempted for tenant ${tenantId} (${reason}): ${e instanceof Error ? e.message : 'error'}`);
    await this.store.forTenant(tenantId, async (trx) => {
      await this.store.updatePayment(trx, c.paymentId, { status: 'failed', error: reason });
      await this.subs.markRenewalFailed(trx, tenantId, now);
      await this.store.insertEvent(trx, { tenantId, type: 'admin_alert', providerEventId: `admin_alert:${reason}:${tenantId}:${cairoDay(now)}`, payload: { reason, paymentId: c.paymentId } });
    });
    if (reason === 'card_undecryptable') await this.alert(tenantId, now, `card_unusable|${cairoDay(now)}`, billingAlert.cardUnusable());
  }

  private async notify(tenantId: string, now: Date, key: string, mail: Mail, rendered: Rendered): Promise<void> {
    await this.alert(tenantId, now, key, rendered);
    try {
      const to = await this.store.platform((trx) => this.store.ownerEmail(trx, tenantId));
      if (to) await this.email.send({ to, ...mail });
    } catch (e) {
      // The state change is committed; a mail failure is logged and never fails the batch.
      this.log.warn(`billing email failed for tenant ${tenantId}: ${e instanceof Error ? e.message : 'error'}`);
    }
  }

  private async alert(tenantId: string, now: Date, key: string, rendered: Rendered): Promise<void> {
    try {
      await this.store.forTenant(tenantId, (trx) => this.notifications.enqueue(trx, tenantId, { recipient: 'staff', kind: 'billing', rendered, dedupeKey: `billing|${key}` }, now));
    } catch (e) {
      this.log.warn(`billing alert failed for tenant ${tenantId}: ${e instanceof Error ? e.message : 'error'}`);
    }
  }
}
