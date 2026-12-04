import { Inject, Injectable, Logger, Optional, type OnModuleInit } from '@nestjs/common';
import { apiError } from '../common/api-error';
import { canonicalEgyptPhone } from '../common/egypt';
import { ENV, type Env } from '../config/env.module';
import { PaymentSucceededHooks, type PaymentSucceededEvent, type PaymentSucceededHook } from './payment-hooks';
import type { Attribution, RefSource, ReferralRepo, RewardRow, RewardStatus } from './referral.repo';
import { SubscriptionService, type Trx } from './subscription.service';
import { REFERRAL_REPO, SUBSCRIPTION_SERVICE_NOW } from './billing.tokens';

export const REWARD_MONTHS = 1;
export const REFERRAL_CAP_MONTHS = 12;
export const CAP_WINDOW_MS = 365 * 86_400_000;
export const DEFAULT_PUBLIC_BASE_URL = 'https://mudarris.online';

export type ResolvedRef = { referrerTenantId: string; source: RefSource };

/** Crockford codes are stored uppercase; people type them any way. `T-` and the body are uppercased, `fam_` matched case-insensitively. */
export function parseRef(raw: string | undefined | null): { kind: 'teacher' | 'family'; code: string } | null {
  if (typeof raw !== 'string') return null;
  const s = raw.trim();
  const t = /^t-([0-9a-z]{4})$/i.exec(s);
  if (t) return { kind: 'teacher', code: `T-${t[1].toUpperCase()}` };
  const f = /^fam_([0-9a-z]{6})$/i.exec(s);
  if (f) return { kind: 'family', code: `fam_${f[1].toUpperCase()}` };
  return null;
}

/** `T-XXXX` -> teacher, `fam_XXXXXX` -> family; anything else (or unknown) -> null. Never throws on bad input. */
export async function resolveRef(repo: ReferralRepo, trx: Trx, ref: string | undefined): Promise<ResolvedRef | null> {
  const p = parseRef(ref);
  if (!p) return null;
  const id = p.kind === 'teacher' ? await repo.tenantByReferralCode(trx, p.code) : await repo.tenantByFamilyCode(trx, p.code);
  return id ? { referrerTenantId: id, source: p.kind } : null;
}

/**
 * Attribution is set once at signup and never changes: a no-op when any attribution column is already set
 * (the SQL write is guarded the same way). `signupRef` keeps what was typed, even when it did not resolve.
 */
export async function recordAttribution(repo: ReferralRepo, trx: Trx, tenantId: string, ref: string | undefined, resolved: ResolvedRef | null): Promise<boolean> {
  const current = await repo.attribution(trx, tenantId);
  if (!current || current.referredByTenantId || current.source || current.signupRef) return false;
  if (ref === undefined && !resolved) return false;
  // A tenant is never its own referrer.
  const r = resolved && resolved.referrerTenantId !== tenantId ? resolved : null;
  return repo.setAttribution(trx, tenantId, { referredByTenantId: r?.referrerTenantId ?? null, source: r?.source ?? null, signupRef: ref ?? null });
}

/** Start of the cap window that contains `now`: 365-day windows counted from the referrer's first granted reward. */
export function capWindowStart(first: Date | null, now: Date): Date {
  if (!first) return now;
  const idx = Math.max(0, Math.floor((now.getTime() - first.getTime()) / CAP_WINDOW_MS));
  return new Date(first.getTime() + idx * CAP_WINDOW_MS);
}

export interface ReferralSummary {
  code: string | null;
  link: string | null;
  familyInviteLink: string | null;
  rewards: { id: string; source: RefSource; status: RewardRow['status']; months: number; grantedAt: Date | null; createdAt: Date }[];
  monthsGrantedThisYear: number;
  capRemaining: number;
}

const sameEmail = (a: string, b: string) => a.trim().toLowerCase() === b.trim().toLowerCase();

@Injectable()
export class ReferralService implements PaymentSucceededHook, OnModuleInit {
  private readonly log = new Logger('Referral');

  constructor(
    @Inject(REFERRAL_REPO) private readonly repo: ReferralRepo,
    private readonly subs: SubscriptionService,
    @Optional() private readonly hooks?: PaymentSucceededHooks,
    @Optional() @Inject(ENV) private readonly env?: Env,
    @Optional() @Inject(SUBSCRIPTION_SERVICE_NOW) private readonly now: () => Date = () => new Date(),
  ) {}

  onModuleInit(): void {
    this.hooks?.register(this);
  }

  private baseUrl(): string {
    return (this.env?.PUBLIC_BASE_URL ?? DEFAULT_PUBLIC_BASE_URL).replace(/\/+$/, '');
  }

  resolveRef(trx: Trx, ref: string | undefined): Promise<ResolvedRef | null> {
    return resolveRef(this.repo, trx, ref);
  }

  /**
   * Resolves a typed ref in its own platform transaction; null on any failure. Used by `/join`.
   * Platform is justified: the route is public (no tenant yet) and family_invite_links is tenant-RLS; the lookup is a code -> id read.
   */
  async resolveRefSafe(ref: string | undefined): Promise<ResolvedRef | null> {
    if (!parseRef(ref)) return null;
    try {
      return await this.repo.platform((trx) => this.resolveRef(trx, ref));
    } catch (e) {
      this.log.warn(`ref resolution failed: ${e instanceof Error ? e.message : 'error'}`);
      return null;
    }
  }

  async onPaymentSucceeded(e: PaymentSucceededEvent): Promise<void> {
    await this.onFirstPayment(e.paymentId);
  }

  /**
   * Called after a payment succeeds. Rewards only the referred tenant's first successful payment: a pending
   * `referral_rewards` row is inserted (UNIQUE referred_tenant_id) and then processed in its own transaction.
   * The pending row survives a failure, so the billing job's retry scan can finish it.
   */
  async onFirstPayment(paymentId: string): Promise<void> {
    const rewardId = await this.repo.platform(async (trx) => {
      const pay = await this.repo.payment(trx, paymentId);
      if (!pay || pay.status !== 'success') return null;
      const a = await this.repo.attribution(trx, pay.tenantId);
      if (!a?.referredByTenantId || !a.source) return null;
      if ((await this.repo.firstSuccessPaymentId(trx, pay.tenantId)) !== paymentId) return null;
      await this.repo.insertPending(trx, { referrerTenantId: a.referredByTenantId, referredTenantId: pay.tenantId, source: a.source, triggerPaymentId: paymentId });
      const r = await this.repo.rewardByReferred(trx, pay.tenantId);
      return r && r.status === 'pending' ? r.id : null;
    });
    if (rewardId) await this.processReward(rewardId);
  }

  /** Decides and applies one pending reward atomically (serialised per referrer). Not pending -> no-op. */
  async processReward(rewardId: string): Promise<void> {
    await this.repo.platform(async (trx) => {
      const peek = await this.repo.lockReward(trx, rewardId);
      if (!peek || peek.status !== 'pending') return;
      await this.repo.lockReferrer(trx, peek.referrerTenantId);
      const r = await this.repo.lockReward(trx, rewardId);
      if (!r || r.status !== 'pending') return;
      const now = this.now();

      if (await this.isSelfReferral(trx, r)) {
        await this.repo.updateReward(trx, r.id, { status: 'held_fraud', months: 0, grantedAt: null });
        return;
      }

      await this.grantReward(trx, r, now);
    });
  }

  /** Credits both sides (referrer subject to the cap, referred never capped) and finalizes the row. Caller holds the locks. */
  private async grantReward(trx: Trx, r: RewardRow, now: Date): Promise<{ status: RewardStatus; months: number }> {
    const first = await this.repo.firstGrantedAt(trx, r.referrerTenantId);
    const used = await this.repo.grantedMonthsSince(trx, r.referrerTenantId, capWindowStart(first, now));
    let referrerMonths = used + REWARD_MONTHS <= REFERRAL_CAP_MONTHS ? REWARD_MONTHS : 0;
    // A cancelled tenant has no subscription to credit (applyCredit would refuse and the row would retry forever):
    // skip that side, grant the other normally, record why, and finalize.
    const referrerCancelled = (await this.subs.getForTenant(trx, r.referrerTenantId)).status === 'cancelled';
    const referredCancelled = (await this.subs.getForTenant(trx, r.referredTenantId)).status === 'cancelled';
    if (referrerCancelled) referrerMonths = 0;
    for (const [side, tenantId, skipped] of [['referrer', r.referrerTenantId, referrerCancelled], ['referred', r.referredTenantId, referredCancelled]] as const) {
      if (skipped) await this.repo.insertEvent(trx, { tenantId, type: 'referral_side_skipped', payload: { rewardId: r.id, side, reason: 'subscription_cancelled' } });
    }

    // The referred side is never capped. Each side's writes need that tenant's RLS context (summary change feed).
    if (!referredCancelled) {
      await this.repo.asTenant(trx, r.referredTenantId);
      await this.subs.applyCredit(trx, r.referredTenantId, REWARD_MONTHS);
    }
    if (referrerMonths > 0) {
      await this.repo.asTenant(trx, r.referrerTenantId);
      await this.subs.applyCredit(trx, r.referrerTenantId, referrerMonths);
    }
    await this.repo.updateReward(trx, r.id, referrerMonths > 0 ? { status: 'granted', months: referrerMonths, grantedAt: now } : { status: 'capped', months: 0, grantedAt: null });
    return referrerMonths > 0 ? { status: 'granted', months: referrerMonths } : { status: 'capped', months: 0 };
  }

  /**
   * Admin resolution of a `held_fraud` reward. `grant` credits both sides exactly as an automatic reward would
   * (cap still applies to the referrer); `reject` leaves it unpaid. Resolved once per reward: any later call is
   * 409 `reward_already_resolved` (or `reward_not_held` once the row left held_fraud). `record` runs in the same
   * transaction (the audit row), so decision and audit commit together.
   */
  async resolveHeld(rewardId: string, decision: 'grant' | 'reject', record?: (trx: Trx, r: RewardRow) => Promise<void>): Promise<{ status: RewardStatus; months: number }> {
    return this.repo.platform(async (trx) => {
      const peek = await this.repo.lockReward(trx, rewardId);
      if (!peek) throw apiError(404, 'reward_not_found');
      if (peek.status !== 'held_fraud') throw apiError(409, 'reward_not_held');
      await this.repo.lockReferrer(trx, peek.referrerTenantId);
      const r = await this.repo.lockReward(trx, rewardId);
      if (!r || r.status !== 'held_fraud') throw apiError(409, 'reward_not_held');
      if (!(await this.repo.claimResolution(trx, r, decision))) throw apiError(409, 'reward_already_resolved');
      let out: { status: RewardStatus; months: number } = { status: 'held_fraud', months: 0 };
      if (decision === 'grant') {
        out = await this.grantReward(trx, r, this.now());
      }
      if (record) await record(trx, r);
      return out;
    });
  }

  private async isSelfReferral(trx: Trx, r: RewardRow): Promise<boolean> {
    const a = await this.repo.ownerContact(trx, r.referrerTenantId);
    const b = await this.repo.ownerContact(trx, r.referredTenantId);
    if (a.emails.some((x) => b.emails.some((y) => sameEmail(x, y)))) return true;
    const pa = a.phone ? canonicalEgyptPhone(a.phone) : null;
    const pb = b.phone ? canonicalEgyptPhone(b.phone) : null;
    if (pa && pb && pa === pb) return true;
    const fa = await this.repo.fingerprints(trx, r.referrerTenantId);
    const fb = new Set(await this.repo.fingerprints(trx, r.referredTenantId));
    return fa.some((f) => fb.has(f));
  }

  /** Billing-job scan: finishes pending rewards and creates rewards the hook never got to insert. Never throws. */
  async retryPending(limit = 50): Promise<number> {
    let done = 0;
    const unrewarded = await this.repo.platform((trx) => this.repo.listUnrewarded(trx, limit));
    for (const paymentId of unrewarded) {
      try {
        await this.onFirstPayment(paymentId);
        done++;
      } catch (e) {
        this.log.error(`referral retry failed for payment ${paymentId}: ${e instanceof Error ? e.message : 'error'}`);
      }
    }
    const pending = await this.repo.platform((trx) => this.repo.listPending(trx, limit));
    for (const p of pending) {
      try {
        await this.processReward(p.id);
        done++;
      } catch (e) {
        this.log.error(`referral retry failed for reward ${p.id}: ${e instanceof Error ? e.message : 'error'}`);
      }
    }
    return done;
  }

  linkFor(code: string): string {
    return `${this.baseUrl()}/join?ref=${encodeURIComponent(code)}`;
  }

  async summary(tenantId: string): Promise<ReferralSummary> {
    const now = this.now();
    return this.repo.tenant(tenantId, async (trx) => {
      const c = await this.repo.codes(trx, tenantId);
      const rewards = await this.repo.rewardsOf(trx, tenantId, 200);
      const first = await this.repo.firstGrantedAt(trx, tenantId);
      const used = await this.repo.grantedMonthsSince(trx, tenantId, capWindowStart(first, now));
      return {
        code: c.referralCode,
        link: c.referralCode ? this.linkFor(c.referralCode) : null,
        familyInviteLink: c.familyCode ? this.linkFor(c.familyCode) : null,
        rewards: rewards.map((r) => ({ id: r.id, source: r.source, status: r.status, months: r.months, grantedAt: r.grantedAt, createdAt: r.createdAt })),
        monthsGrantedThisYear: used,
        capRemaining: Math.max(0, REFERRAL_CAP_MONTHS - used),
      };
    });
  }

  /** `GET /join` target: the signup page, with `ref` only when it resolves (validity is never revealed otherwise). */
  async joinRedirect(ref: string | undefined): Promise<string> {
    const p = parseRef(ref);
    const ok = p ? await this.resolveRefSafe(ref) : null;
    const base = `${this.baseUrl()}/signup`;
    return ok && p ? `${base}?ref=${encodeURIComponent(p.code)}` : base;
  }

  /** Family invite text and URL for a tenant. No child, teacher or code data beyond the public invite code. */
  async familyInvite(tenantId: string): Promise<{ text: string; url: string } | null> {
    const code = await this.repo.tenant(tenantId, async (trx) => (await this.repo.codes(trx, tenantId)).familyCode);
    if (!code) return null;
    const url = this.linkFor(code);
    return { text: `جرّب تطبيق مدرّس — ولي الأمر بيتابع كل مدرّسي ابنه في تطبيق واحد: ${url}`, url };
  }
}

export type { Attribution };
