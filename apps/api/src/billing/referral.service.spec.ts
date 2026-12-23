import { MemPlans, TRX } from './mem-billing.testkit';
import { PaymentSucceededHooks } from './payment-hooks';
import type { Attribution, ReferralRepo, RefSource, RewardRow } from './referral.repo';
import { capWindowStart, parseRef, recordAttribution, ReferralService, resolveRef } from './referral.service';
import { addMonthsCairo, type SubState } from './subscription-machine';
import { SubscriptionService, type SubRecord, type SubscriptionRepo, type SummaryRow, type Trx, type UsageCounter } from './subscription.service';

const DAY = 86_400_000;
const NOW = new Date('2027-03-10T10:00:00Z');
const END = new Date('2027-04-10T10:00:00Z');

interface MemTenant {
  referralCode: string; familyCode: string; emails: string[]; phone: string | null; fingerprints: string[];
  attr: Attribution;
}

class MemRepo implements ReferralRepo {
  tenants = new Map<string, MemTenant>();
  payments = new Map<string, { tenantId: string; status: string; paidAt: Date }>();
  rewards: RewardRow[] = [];
  failOwnerContact = false;
  seq = 0;

  addTenant(id: string, o: Partial<MemTenant> = {}) {
    this.tenants.set(id, {
      referralCode: `T-${id.toUpperCase().padEnd(4, 'X').slice(0, 4)}`, familyCode: `fam_${id.toUpperCase().padEnd(6, 'X').slice(0, 6)}`,
      emails: [`${id}@x.com`], phone: null, fingerprints: [], attr: { referredByTenantId: null, source: null, signupRef: null }, ...o,
    });
  }
  pay(id: string, tenantId: string, status = 'success', paidAt = NOW) { this.payments.set(id, { tenantId, status, paidAt }); }

  async platform<T>(fn: (trx: Trx) => Promise<T>) { return fn(TRX); }
  async tenant<T>(_t: string, fn: (trx: Trx) => Promise<T>) { return fn(TRX); }
  async asTenant() { /* rls context only */ }
  async tenantByReferralCode(_t: Trx, code: string) { return [...this.tenants].find(([, t]) => t.referralCode === code)?.[0] ?? null; }
  async tenantByFamilyCode(_t: Trx, code: string) { return [...this.tenants].find(([, t]) => t.familyCode === code)?.[0] ?? null; }
  async attribution(_t: Trx, id: string) { return this.tenants.get(id)?.attr ?? null; }
  async setAttribution(_t: Trx, id: string, a: { referredByTenantId: string | null; source: RefSource | null; signupRef: string | null }) {
    const t = this.tenants.get(id)!;
    // the same guard as the SQL: only while nothing is set
    if (t.attr.referredByTenantId || t.attr.source || t.attr.signupRef) return false;
    t.attr = { referredByTenantId: a.referredByTenantId, source: a.source, signupRef: a.signupRef };
    return true;
  }
  async codes(_t: Trx, id: string) { const t = this.tenants.get(id)!; return { referralCode: t.referralCode, familyCode: t.familyCode }; }
  async payment(_t: Trx, id: string) { return this.payments.get(id) ?? null; }
  async firstSuccessPaymentId(_t: Trx, tenantId: string) {
    const ok = [...this.payments].filter(([, p]) => p.tenantId === tenantId && p.status === 'success').sort((a, b) => a[1].paidAt.getTime() - b[1].paidAt.getTime() || a[0].localeCompare(b[0]));
    return ok[0]?.[0] ?? null;
  }
  async insertPending(_t: Trx, r: { referrerTenantId: string; referredTenantId: string; source: RefSource; triggerPaymentId: string }) {
    if (this.rewards.some((x) => x.referredTenantId === r.referredTenantId)) return false;
    this.rewards.push({ id: `rw${++this.seq}`, ...r, status: 'pending', months: 1, grantedAt: null, createdAt: NOW });
    return true;
  }
  async rewardByReferred(_t: Trx, id: string) { return this.rewards.find((r) => r.referredTenantId === id) ?? null; }
  async lockReward(_t: Trx, id: string) { return this.rewards.find((r) => r.id === id) ?? null; }
  async lockReferrer() { /* serialisation only */ }
  async firstGrantedAt(_t: Trx, ref: string) {
    const d = this.rewards.filter((r) => r.referrerTenantId === ref && r.status === 'granted').map((r) => r.grantedAt!.getTime());
    return d.length ? new Date(Math.min(...d)) : null;
  }
  async grantedMonthsSince(_t: Trx, ref: string, since: Date) {
    return this.rewards.filter((r) => r.referrerTenantId === ref && r.status === 'granted' && r.grantedAt! >= since).reduce((n, r) => n + r.months, 0);
  }
  async ownerContact(_t: Trx, id: string) {
    if (this.failOwnerContact) throw new Error('db down');
    const t = this.tenants.get(id)!;
    return { emails: t.emails, phone: t.phone };
  }
  async fingerprints(_t: Trx, id: string) { return this.tenants.get(id)!.fingerprints; }
  async updateReward(_t: Trx, id: string, p: { status: RewardRow['status']; months: number; grantedAt: Date | null }) {
    Object.assign(this.rewards.find((r) => r.id === id)!, p);
  }
  async listPending() { return this.rewards.filter((r) => r.status === 'pending'); }
  async listUnrewarded() {
    const out: string[] = [];
    for (const [id, t] of this.tenants) {
      if (!t.attr.referredByTenantId || this.rewards.some((r) => r.referredTenantId === id)) continue;
      const first = await this.firstSuccessPaymentId(TRX, id);
      if (first) out.push(first);
    }
    return out;
  }
  async rewardsOf(_t: Trx, ref: string) { return this.rewards.filter((r) => r.referrerTenantId === ref); }
  resolved = new Set<string>();
  async claimResolution(_t: Trx, r: { id: string }) { if (this.resolved.has(r.id)) return false; this.resolved.add(r.id); return true; }
  events: { tenantId: string; type: string; payload: object }[] = [];
  async insertEvent(_t: Trx, e: { tenantId: string; type: string; payload: object }) { this.events.push(e); }
}

/** Per-tenant subscription records so credit on one tenant never touches another. */
class MultiSubRepo implements SubscriptionRepo {
  async lockSeq() { /* no-op */ }
  recs = new Map<string, SubRecord>();
  set(tenant: string, s: Partial<SubState>) {
    this.recs.set(tenant, {
      id: `sub-${tenant}`,
      priceEgp: '399.00',
      state: { status: 'active', planCode: 'pro', interval: 'month', trialEndsAt: null, currentPeriodEnd: END, pastDueSince: null, autoRenew: true, cancelAtPeriodEnd: false, creditMonths: 0, paymentMethod: 'card', ...s },
    });
  }
  async load(_t: Trx, tenant: string) { return this.recs.get(tenant) ?? null; }
  async save(_t: Trx, tenant: string, state: SubState) { this.recs.set(tenant, { ...this.recs.get(tenant)!, state }); }
  async setTenantStatus() { /* mirror */ }
  async writeSummary(...args: [Trx, string, SummaryRow]) { void args; }
  async addEvent() { /* log */ }
  async scheduledChange() { return null; }
  state(t: string) { return this.recs.get(t)!.state; }
}

const usage: UsageCounter = { count: async () => ({ students: 1, assistants: 0 }) };

function setup() {
  const repo = new MemRepo();
  const subRepo = new MultiSubRepo();
  const subs = new SubscriptionService(subRepo, usage, new MemPlans(), () => NOW);
  const svc = new ReferralService(repo, subs, undefined, undefined, () => NOW);
  repo.addTenant('ref');
  repo.addTenant('new', { attr: { referredByTenantId: 'ref', source: 'teacher', signupRef: 'T-REFX' } });
  subRepo.set('ref', {});
  subRepo.set('new', { currentPeriodEnd: NOW });
  repo.pay('p1', 'new');
  return { repo, subRepo, subs, svc };
}

describe('ref parsing and attribution', () => {
  it('normalises case: T- body uppercased, fam_ prefix case-insensitive', () => {
    expect(parseRef(' t-8kq3 ')).toEqual({ kind: 'teacher', code: 'T-8KQ3' });
    expect(parseRef('FAM_8kq3zx')).toEqual({ kind: 'family', code: 'fam_8KQ3ZX' });
    expect(parseRef('x-8kq3')).toBeNull();
    expect(parseRef('T-8KQ')).toBeNull();
    expect(parseRef(undefined)).toBeNull();
  });

  it('resolves teacher and family refs, lowercase input included; unknown is null', async () => {
    const { repo } = setup();
    repo.addTenant('abc', { referralCode: 'T-8KQ3', familyCode: 'fam_8KQ3ZX' });
    expect(await resolveRef(repo, TRX, 't-8kq3')).toEqual({ referrerTenantId: 'abc', source: 'teacher' });
    expect(await resolveRef(repo, TRX, 'Fam_8kq3zx')).toEqual({ referrerTenantId: 'abc', source: 'family' });
    expect(await resolveRef(repo, TRX, 'T-ZZZZ')).toBeNull();
    expect(await resolveRef(repo, TRX, 'garbage')).toBeNull();
  });

  it('is immutable: a second call cannot change referred_by, source or signup_ref', async () => {
    const { repo } = setup();
    repo.addTenant('fresh');
    repo.addTenant('other');
    expect(await recordAttribution(repo, TRX, 'fresh', 'T-REFX', { referrerTenantId: 'ref', source: 'teacher' })).toBe(true);
    expect(await recordAttribution(repo, TRX, 'fresh', 'fam_OTHERX', { referrerTenantId: 'other', source: 'family' })).toBe(false);
    expect(repo.tenants.get('fresh')!.attr).toEqual({ referredByTenantId: 'ref', source: 'teacher', signupRef: 'T-REFX' });
  });

  it('an unknown ref still stores what was typed but no attribution', async () => {
    const { repo } = setup();
    repo.addTenant('fresh');
    await recordAttribution(repo, TRX, 'fresh', 'T-NOPE', null);
    expect(repo.tenants.get('fresh')!.attr).toEqual({ referredByTenantId: null, source: null, signupRef: 'T-NOPE' });
    repo.addTenant('plain');
    expect(await recordAttribution(repo, TRX, 'plain', undefined, null)).toBe(false);
  });
});

describe('rewards', () => {
  it('first success: both tenants +1 Cairo month and a granted row with trigger_payment_id', async () => {
    const { repo, subRepo, svc } = setup();
    await svc.onFirstPayment('p1');
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(addMonthsCairo(END, 1));
    expect(subRepo.state('new').currentPeriodEnd).toEqual(addMonthsCairo(NOW, 1));
    expect(repo.rewards).toHaveLength(1);
    expect(repo.rewards[0]).toMatchObject({ status: 'granted', months: 1, triggerPaymentId: 'p1', referrerTenantId: 'ref', referredTenantId: 'new', source: 'teacher' });
    expect(repo.rewards[0].grantedAt).toEqual(NOW);
  });

  it('a second payment by the same referred teacher grants nothing', async () => {
    const { repo, subRepo, svc } = setup();
    await svc.onFirstPayment('p1');
    repo.pay('p2', 'new', 'success', new Date(NOW.getTime() + 30 * DAY));
    const end = subRepo.state('ref').currentPeriodEnd;
    await svc.onFirstPayment('p2');
    expect(repo.rewards).toHaveLength(1);
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(end);
  });

  it('a later success after an earlier failed one is still the first success; a replay of p1 is a no-op', async () => {
    const { repo, subRepo, svc } = setup();
    repo.pay('p0', 'new', 'failed', new Date(NOW.getTime() - DAY));
    await svc.onFirstPayment('p1');
    await svc.onFirstPayment('p1');
    expect(repo.rewards).toHaveLength(1);
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(addMonthsCairo(END, 1));
  });

  it('a failed or pending payment, an unknown payment, a trial start and sign-up grant nothing', async () => {
    const { repo, subRepo, svc } = setup();
    repo.payments.delete('p1'); // no successful payment yet: sign-up and trial only
    repo.pay('pf', 'new', 'failed');
    repo.pay('pp', 'new', 'pending');
    await svc.onFirstPayment('pf');
    await svc.onFirstPayment('pp');
    await svc.onFirstPayment('nope');
    repo.addTenant('trialist', { attr: { referredByTenantId: 'ref', source: 'teacher', signupRef: 'T-REFX' } });
    await svc.retryPending(); // no payment -> nothing to reward
    expect(repo.rewards).toHaveLength(0);
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(END);
    expect(subRepo.state('ref').creditMonths).toBe(0);
  });

  it('an unreferred tenant paying grants nothing', async () => {
    const { repo, svc } = setup();
    repo.addTenant('solo');
    repo.pay('ps', 'solo');
    await svc.onFirstPayment('ps');
    expect(repo.rewards).toHaveLength(0);
  });

  it.each(['trial', 'suspended'] as const)('referrer in %s gets credit_months, not an extension, applied at its next activation', async (status) => {
    const { repo, subRepo, subs, svc } = setup();
    subRepo.set('ref', { status, currentPeriodEnd: null, trialEndsAt: status === 'trial' ? new Date('2027-03-20T00:00:00Z') : null });
    await svc.onFirstPayment('p1');
    const s = subRepo.state('ref');
    expect(s.creditMonths).toBe(1);
    expect(s.currentPeriodEnd).toBeNull();
    expect(repo.rewards[0].status).toBe('granted');
    // the referred teacher still got his extension
    expect(subRepo.state('new').currentPeriodEnd).toEqual(addMonthsCairo(NOW, 1));
    // next activation: one paid month + the banked month
    const next = await subs.applyPayment(TRX, 'ref', { planCode: 'pro', interval: 'month', amountEgp: '399.00', paidAt: NOW });
    expect(next.currentPeriodEnd).toEqual(addMonthsCairo(NOW, 2));
    expect(next.creditMonths).toBe(0);
  });

  it('a family-sourced reward goes to the inviting tenant and the referred teacher still gets his month', async () => {
    const { repo, subRepo, svc } = setup();
    repo.tenants.get('new')!.attr = { referredByTenantId: 'ref', source: 'family', signupRef: 'fam_REFXXX' };
    await svc.onFirstPayment('p1');
    expect(repo.rewards[0]).toMatchObject({ source: 'family', referrerTenantId: 'ref', status: 'granted' });
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(addMonthsCairo(END, 1));
    expect(subRepo.state('new').currentPeriodEnd).toEqual(addMonthsCairo(NOW, 1));
  });
});

describe('cancelled sides', () => {
  it('a cancelled referred tenant finalizes in one pass, referrer still credited, and the scan does not retry', async () => {
    const { repo, subRepo, svc } = setup();
    subRepo.set('new', { status: 'cancelled', currentPeriodEnd: NOW });
    await svc.onFirstPayment('p1');
    expect(repo.rewards[0]).toMatchObject({ status: 'granted', months: 1 });
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(addMonthsCairo(END, 1));
    expect(subRepo.state('new').currentPeriodEnd).toEqual(NOW);
    expect(repo.events).toEqual([{ tenantId: 'new', type: 'referral_side_skipped', payload: { rewardId: 'rw1', side: 'referred', reason: 'subscription_cancelled' } }]);
    expect(await svc.retryPending()).toBe(0);
  });

  it('a cancelled referrer finalizes as capped months 0 and the referred side is still credited', async () => {
    const { repo, subRepo, svc } = setup();
    subRepo.set('ref', { status: 'cancelled' });
    await svc.onFirstPayment('p1');
    expect(repo.rewards[0]).toMatchObject({ status: 'capped', months: 0 });
    expect(subRepo.state('new').currentPeriodEnd).toEqual(addMonthsCairo(NOW, 1));
    expect(repo.events[0]).toMatchObject({ tenantId: 'ref', type: 'referral_side_skipped' });
    expect(await svc.retryPending()).toBe(0);
  });
});

describe('cap', () => {
  const seed = (repo: MemRepo, firstAt: Date, n = 12) => {
    for (let i = 0; i < n; i++) {
      repo.rewards.push({ id: `old${i}`, referrerTenantId: 'ref', referredTenantId: `old${i}`, source: 'teacher', status: 'granted', months: 1, triggerPaymentId: null, grantedAt: new Date(firstAt.getTime() + i * DAY), createdAt: firstAt });
    }
  };

  it('12 granted months inside the window: referrer side capped (months 0), referred side still +1', async () => {
    const { repo, subRepo, svc } = setup();
    seed(repo, new Date(NOW.getTime() - 100 * DAY));
    await svc.onFirstPayment('p1');
    const r = repo.rewards.find((x) => x.referredTenantId === 'new')!;
    expect(r).toMatchObject({ status: 'capped', months: 0 });
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(END);
    expect(subRepo.state('new').currentPeriodEnd).toEqual(addMonthsCairo(NOW, 1));
  });

  it('11 granted months still leaves room for the 12th', async () => {
    const { repo, svc } = setup();
    seed(repo, new Date(NOW.getTime() - 100 * DAY), 11);
    await svc.onFirstPayment('p1');
    expect(repo.rewards.find((x) => x.referredTenantId === 'new')!.status).toBe('granted');
  });

  it('the 366th day after the first reward starts a new window', async () => {
    const first = new Date('2026-03-10T10:00:00Z');
    const { repo, svc } = setup();
    seed(repo, first);
    // day 364 (365th day) is still the old window; 365 days later exactly is the 366th day
    expect(capWindowStart(first, new Date(first.getTime() + 364 * DAY + 23 * 3_600_000)).getTime()).toBe(first.getTime());
    expect(capWindowStart(first, new Date(first.getTime() + 365 * DAY)).getTime()).toBe(first.getTime() + 365 * DAY);
    // NOW is 365 days after the first reward -> new window, nothing used yet
    expect(NOW.getTime() - first.getTime()).toBe(365 * DAY);
    await svc.onFirstPayment('p1');
    expect(repo.rewards.find((x) => x.referredTenantId === 'new')!.status).toBe('granted');
  });
});

describe('self-referral guard', () => {
  async function held(mut: (r: MemRepo) => void) {
    const { repo, subRepo, svc } = setup();
    mut(repo);
    await svc.onFirstPayment('p1');
    expect(repo.rewards[0]).toMatchObject({ status: 'held_fraud', months: 0 });
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(END);
    expect(subRepo.state('ref').creditMonths).toBe(0);
    expect(subRepo.state('new').currentPeriodEnd).toEqual(NOW);
  }

  it('same owner email, compared case-insensitively and trimmed', () =>
    held((r) => { r.tenants.get('ref')!.emails = ['Owner@Gmail.com']; r.tenants.get('new')!.emails = ['  owner@gmail.COM ']; }));
  it('same canonical Egyptian phone in different formats', () =>
    held((r) => { r.tenants.get('ref')!.phone = '+201001234567'; r.tenants.get('new')!.phone = '01001234567'; }));
  it('same card fingerprint', () =>
    held((r) => { r.tenants.get('ref')!.fingerprints = ['fp-a', 'fp-b']; r.tenants.get('new')!.fingerprints = ['fp-b']; }));

  it('different email, phone and card are not held', async () => {
    const { repo, svc } = setup();
    repo.tenants.get('ref')!.phone = '01001234567';
    repo.tenants.get('new')!.phone = '01111234567';
    repo.tenants.get('ref')!.fingerprints = ['a'];
    repo.tenants.get('new')!.fingerprints = ['b'];
    await svc.onFirstPayment('p1');
    expect(repo.rewards[0].status).toBe('granted');
  });
});

describe('retry', () => {
  it('a failure leaves a pending row that the retry scan finishes', async () => {
    const { repo, subRepo, svc } = setup();
    repo.failOwnerContact = true;
    await expect(svc.onFirstPayment('p1')).rejects.toThrow('db down');
    expect(repo.rewards[0].status).toBe('pending');
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(END);
    repo.failOwnerContact = false;
    expect(await svc.retryPending()).toBe(1);
    expect(repo.rewards[0].status).toBe('granted');
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(addMonthsCairo(END, 1));
    expect(await svc.retryPending()).toBe(0);
  });

  it('rewards a referred first payment the hook never got to record', async () => {
    const { repo, svc } = setup();
    expect(repo.rewards).toHaveLength(0);
    expect(await svc.retryPending()).toBe(1);
    expect(repo.rewards[0]).toMatchObject({ status: 'granted', triggerPaymentId: 'p1' });
  });

  it('registers as a payment hook and rewards on a succeeded event', async () => {
    const { repo, subs } = setup();
    const hooks = new PaymentSucceededHooks();
    const svc = new ReferralService(repo, subs, hooks, undefined, () => NOW);
    svc.onModuleInit();
    await hooks.run({ tenantId: 'new', paymentId: 'p1', kind: 'initial', planCode: 'pro', amountEgp: '399.00' });
    expect(repo.rewards[0]).toMatchObject({ status: 'granted', triggerPaymentId: 'p1' });
  });
});

describe('summary and invite', () => {
  it('summary: code, links, rewards, months this year and cap remaining', async () => {
    const { repo, svc } = setup();
    await svc.onFirstPayment('p1');
    const s = await svc.summary('ref');
    expect(s.code).toBe('T-REFX');
    expect(s.link).toBe('https://mudarris.online/join?ref=T-REFX');
    expect(s.familyInviteLink).toBe('https://mudarris.online/join?ref=fam_REFXXX');
    expect(s.rewards).toHaveLength(1);
    expect(s.monthsGrantedThisYear).toBe(1);
    expect(s.capRemaining).toBe(11);
    expect(repo.rewards[0].status).toBe('granted');
  });

  it('family invite: Arabic text with the url; no student, device, code or name keys', async () => {
    const { svc } = setup();
    const inv = await svc.familyInvite('ref');
    expect(inv!.url).toBe('https://mudarris.online/join?ref=fam_REFXXX');
    expect(inv!.text).toContain(inv!.url);
    expect(inv!.text).toMatch(/[؀-ۿ]/);
    expect(Object.keys(inv!).sort()).toEqual(['text', 'url']);
    const keys = JSON.stringify(Object.keys(inv!));
    expect(keys).not.toMatch(/student|device|code|name/i);
  });

  it('join redirect: valid ref carries it (normalised), unknown goes to plain signup', async () => {
    const { svc } = setup();
    expect(await svc.joinRedirect('t-refx')).toBe('https://mudarris.online/signup?ref=T-REFX');
    expect(await svc.joinRedirect('T-NOPE')).toBe('https://mudarris.online/signup');
    expect(await svc.joinRedirect(undefined)).toBe('https://mudarris.online/signup');
    expect(await svc.joinRedirect('x'.repeat(40))).toBe('https://mudarris.online/signup');
  });
});

describe('admin resolution of held_fraud rewards', () => {
  async function heldSetup() {
    const s = setup();
    s.repo.tenants.get('ref')!.emails = ['same@x.com'];
    s.repo.tenants.get('new')!.emails = ['same@x.com'];
    await s.svc.onFirstPayment('p1');
    expect(s.repo.rewards[0].status).toBe('held_fraud');
    return s;
  }

  it('grant credits both sides once and records in the same transaction; a second resolve is 409', async () => {
    const { repo, subRepo, svc } = await heldSetup();
    const record = jest.fn(async () => undefined);
    const out = await svc.resolveHeld(repo.rewards[0].id, 'grant', record);
    expect(out).toEqual({ status: 'granted', months: 1 });
    expect(record).toHaveBeenCalledTimes(1);
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(addMonthsCairo(END, 1));
    expect(subRepo.state('new').currentPeriodEnd).toEqual(addMonthsCairo(NOW, 1));
    await expect(svc.resolveHeld(repo.rewards[0].id, 'grant')).rejects.toMatchObject({ response: { code: 'reward_not_held' } });
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(addMonthsCairo(END, 1)); // not twice
  });

  it('reject credits nobody and cannot be resolved again (grant after reject is 409)', async () => {
    const { repo, subRepo, svc } = await heldSetup();
    expect(await svc.resolveHeld(repo.rewards[0].id, 'reject')).toEqual({ status: 'held_fraud', months: 0 });
    expect(subRepo.state('ref').currentPeriodEnd).toEqual(END);
    await expect(svc.resolveHeld(repo.rewards[0].id, 'grant')).rejects.toMatchObject({ response: { code: 'reward_already_resolved' } });
    expect(subRepo.state('new').creditMonths).toBe(0);
  });

  it('a reward that is not held, or unknown, is refused', async () => {
    const { repo, svc } = setup();
    await svc.onFirstPayment('p1');
    expect(repo.rewards[0].status).toBe('granted');
    await expect(svc.resolveHeld(repo.rewards[0].id, 'grant')).rejects.toMatchObject({ response: { code: 'reward_not_held' } });
    await expect(svc.resolveHeld('nope', 'grant')).rejects.toMatchObject({ response: { code: 'reward_not_found' } });
  });
});
