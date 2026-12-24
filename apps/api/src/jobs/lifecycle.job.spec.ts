import { AuditService } from '../audit/audit.service';
import { encryptToken } from '../billing/card-crypto';
import { FakeGateway } from '../billing/fake.gateway';
import type { LifecycleCandidate, LifecycleStore } from '../billing/lifecycle/lifecycle.store';
import { MemBillingStore, MemPlans, MemSubRepo, usage, type MemCard } from '../billing/mem-billing.testkit';
import { PaymentSucceededHooks } from '../billing/payment-hooks';
import type { OnboardingService } from '../billing/onboarding.service';
import type { SubState } from '../billing/subscription-machine';
import { SubscriptionService } from '../billing/subscription.service';
import { WebhookService } from '../billing/webhook.service';
import type { EmailMessage } from '../email/email-sender';
import type { NotificationService } from '../notifications/notification.service';
import { BillingJob } from './billing.job';
import { DUNNING_OWNED_KINDS, LifecycleJob, nudgesFor } from './lifecycle.job';

const T = 't1';
const KEY = Buffer.alloc(32, 7);
const at = (iso: string) => new Date(iso);
// Trial created 2027-01-01 (Cairo), ends 2027-01-31 (30 Cairo days later).
const TRIAL_START = at('2027-01-01T10:00:00Z');
const TRIAL_END = at('2027-01-31T10:00:00Z');

class MemLifecycleStore implements LifecycleStore {
  cands: LifecycleCandidate[] = [];
  sent = new Set<string>();
  async listCandidates() { return this.cands; }
  async wasSent(_t: unknown, t: string, k: string, p: string) { return this.sent.has(`${t}|${k}|${p}`); }
  async claim(_t: unknown, t: string, k: string, p: string) {
    const id = `${t}|${k}|${p}`;
    if (this.sent.has(id)) return false;
    this.sent.add(id);
    return true;
  }
}

const trial = (o: Partial<LifecycleCandidate> = {}): LifecycleCandidate => ({ tenantId: T, status: 'trial', subscriptionId: 'sub1', startedAt: TRIAL_START, planName: 'محترف', trialEndsAt: TRIAL_END, currentPeriodEnd: null, suspendedAt: null, hasPaid: false, ...o });

function lifecycleSetup(o: { done?: number; emailFails?: string[]; gender?: 'male' | 'female' } = {}) {
  const billing = new MemBillingStore();
  const store = new MemLifecycleStore();
  const alerts: { tenant: string; kind: string; title: string; dedupeKey: string }[] = [];
  const notifications = {
    voice: async () => ({ honorific: o.gender === 'female' ? 'miss' : 'mister', gender: o.gender ?? 'male', displayName: 'أحمد', timezone: 'Africa/Cairo', quietStart: null, quietEnd: null }),
    enqueue: async (_t: unknown, tenant: string, n: { kind: string; rendered: { title: string }; dedupeKey: string }) => { alerts.push({ tenant, kind: n.kind, title: n.rendered.title, dedupeKey: n.dedupeKey }); return { id: 'n', deliveries: 0 }; },
  } as unknown as NotificationService;
  let done = o.done ?? 0;
  const keys = ['group_created', 'students_added', 'attendance_taken', 'invoices_issued', 'family_code_shared'];
  const onboarding = { checklist: async () => keys.map((key, i) => ({ key, reachedAt: i < done ? '2027-01-02T00:00:00Z' : null })) } as unknown as OnboardingService;
  const sent: EmailMessage[] = [];
  const email = { delivers: true, send: async (m: EmailMessage) => { if (o.emailFails?.includes(m.to)) throw new Error('smtp down'); sent.push(m); } };
  const referral = { summary: async () => ({ link: 'https://mudarris.online/join?ref=T-ABC123' }) } as never;
  const job = new LifecycleJob(billing, store, notifications, onboarding, email, referral);
  return { billing, store, alerts, sent, job, setDone: (n: number) => { done = n; } };
}

describe('nudgesFor (Cairo days)', () => {
  it('maps trial days 1, 7, 25 and 29; other days nothing', () => {
    const kind = (iso: string) => nudgesFor(trial(), at(iso)).map((d) => d.kind);
    expect(kind('2027-01-01T10:00:00Z')).toEqual([]); // day 0
    expect(kind('2027-01-02T10:00:00Z')).toEqual(['trial_d1']);
    expect(kind('2027-01-08T10:00:00Z')).toEqual(['trial_d7']);
    expect(kind('2027-01-26T10:00:00Z')).toEqual(['trial_d25']);
    expect(kind('2027-01-30T10:00:00Z')).toEqual(['trial_d29']);
    expect(kind('2027-01-15T10:00:00Z')).toEqual([]);
  });
  it('a 7-day trial: welcome on day 1, then its last days win over the day-7 checklist', () => {
    // As sign-up stores it: ends at the Cairo midnight after the last day.
    const week = trial({ trialEndsAt: at('2027-01-08T22:00:00Z') });
    const days = Array.from({ length: 9 }, (_, d) => nudgesFor(week, new Date(TRIAL_START.getTime() + d * 86_400_000)).map((n) => n.kind).join());
    expect(days).toEqual(['', 'trial_d1', 'trial_d25', '', '', '', 'trial_d29', '', '']);
  });
  it('the day counts from sign-up, so extending a trial does not repeat or delay the welcome', () => {
    const longer = trial({ trialEndsAt: at('2027-03-01T22:00:00Z') });
    expect(nudgesFor(longer, at('2027-01-02T10:00:00Z')).map((d) => d.kind)).toEqual(['trial_d1']);
  });
  it('follows the Cairo calendar day: 22:30 UTC on day 1 is already day 2 in Cairo', () => {
    expect(nudgesFor(trial(), at('2027-01-01T22:30:00Z')).map((d) => d.kind)).toEqual(['trial_d1']);
  });
  it('never produces a dunning-owned kind for any status or day', () => {
    const states: LifecycleCandidate[] = [trial(), trial({ status: 'suspended', suspendedAt: at('2027-01-10T10:00:00Z') }), trial({ status: 'past_due' }), trial({ status: 'active', trialEndsAt: null, currentPeriodEnd: TRIAL_END })];
    for (const c of states) for (let d = 0; d < 120; d++) {
      for (const n of nudgesFor(c, new Date(at('2027-01-01T10:00:00Z').getTime() + d * 86_400_000))) expect(DUNNING_OWNED_KINDS).not.toContain(n.kind);
    }
  });
});

describe('LifecycleJob content', () => {
  it('uses the teacher gender: a female teacher gets feminine forms', async () => {
    const s = lifecycleSetup({ gender: 'female' });
    s.store.cands = [trial()];
    await s.job.runOnce(at('2027-01-02T08:00:00Z'));
    expect(s.sent[0].text).toContain('ميس أحمد');
    expect(s.sent[0].text).toContain('ابدأي');
    // no import feature exists yet, so the welcome email must not link a guide that is a 404
    expect(s.sent[0].text).not.toContain('/help/import');
  });

  it('winback loads the referral link and carries the offer', async () => {
    const s = lifecycleSetup();
    s.store.cands = [trial({ status: 'suspended', suspendedAt: at('2027-02-01T10:00:00Z'), hasPaid: true, currentPeriodEnd: at('2027-01-10T10:00:00Z') })];
    await s.job.runOnce(at('2027-02-08T12:00:00Z'));
    await s.job.runOnce(at('2027-03-03T12:00:00Z'));
    expect(s.sent).toHaveLength(2);
    for (const m of s.sent) {
      expect(m.text).toContain('join?ref=T-ABC123');
      expect(m.text).toContain('شهر هدية');
    }
  });
});

describe('LifecycleJob', () => {
  it('day-1 tenant gets trial_d1 once; running twice sends once (dedupe)', async () => {
    const s = lifecycleSetup();
    s.store.cands = [trial()];
    const r1 = await s.job.runOnce(at('2027-01-02T08:00:00Z'));
    expect(r1).toEqual({ sent: 1, skipped: 0, failed: [] });
    expect(s.sent).toHaveLength(1);
    expect(s.sent[0].to).toBe('owner@example.com');
    expect(s.sent[0].text).toContain('مستر أحمد');
    // The days and the plan are the admin's (billing_settings), not fixed words.
    expect(s.sent[0].text).toContain('29 يوم تجربة مجانية بحدود باقة «محترف»');
    const r2 = await s.job.runOnce(at('2027-01-02T20:00:00Z'));
    expect(r2.sent).toBe(0);
    expect(r2.skipped).toBe(1);
    expect(s.sent).toHaveLength(1);
    expect(s.alerts).toHaveLength(1);
  });

  it('enqueues the in-app staff alert (billing_notice) alongside the email', async () => {
    const s = lifecycleSetup();
    s.store.cands = [trial()];
    await s.job.runOnce(at('2027-01-02T08:00:00Z'));
    expect(s.alerts).toEqual([{ tenant: T, kind: 'billing_notice', title: expect.stringContaining('مستر أحمد'), dedupeKey: 'lifecycle|trial_d1|sub1' }]);
  });

  it('trial day 25 carries the referral link and 29 is sent on its own day', async () => {
    const s = lifecycleSetup();
    s.store.cands = [trial()];
    await s.job.runOnce(at('2027-01-26T08:00:00Z'));
    expect(s.sent[0].text).toContain('5 أيام');
    expect(s.sent[0].text).toContain('join?ref=T-ABC123');
    await s.job.runOnce(at('2027-01-27T08:00:00Z'));
    expect(s.sent).toHaveLength(1);
    await s.job.runOnce(at('2027-01-30T08:00:00Z'));
    expect(s.sent).toHaveLength(2);
    expect(s.sent[1].subject).toContain('بكرة');
  });

  it('trial_d7 states the progress and the missing step; skipped when all five are done', async () => {
    const s = lifecycleSetup({ done: 2 });
    s.store.cands = [trial()];
    await s.job.runOnce(at('2027-01-08T08:00:00Z'));
    expect(s.sent[0].text).toContain('2 من 5');
    expect(s.sent[0].text).toContain('تسجيل حضور');

    const all = lifecycleSetup({ done: 5 });
    all.store.cands = [trial()];
    const r = await all.job.runOnce(at('2027-01-08T08:00:00Z'));
    expect(r).toEqual({ sent: 0, skipped: 1, failed: [] });
    expect(all.sent).toHaveLength(0);
    expect(all.alerts).toHaveLength(0);
  });

  it('a converted (active) trial gets no trial nudges', async () => {
    const s = lifecycleSetup();
    s.store.cands = [trial({ status: 'active', currentPeriodEnd: at('2027-03-01T00:00:00Z'), hasPaid: true })];
    for (const d of ['2027-01-02', '2027-01-08', '2027-01-26', '2027-01-30']) await s.job.runOnce(at(`${d}T08:00:00Z`));
    expect(s.sent).toHaveLength(0);
  });

  it('lapsed trial: trial_expired once; suspended +7 and +30 days: winback', async () => {
    const s = lifecycleSetup();
    const susp = at('2027-01-31T22:30:00Z'); // Cairo 2027-02-01
    s.store.cands = [trial({ status: 'suspended', suspendedAt: susp })];
    await s.job.runOnce(at('2027-02-01T08:00:00Z'));
    await s.job.runOnce(at('2027-02-02T08:00:00Z'));
    expect(s.sent).toHaveLength(1);
    expect(s.sent[0].text).toContain('أمان');
    await s.job.runOnce(at('2027-02-08T08:00:00Z'));
    expect(s.sent).toHaveLength(2);
    expect(s.sent[1].subject).toContain('وحشتنا');
    await s.job.runOnce(at('2027-03-03T08:00:00Z'));
    expect(s.sent).toHaveLength(3);
    expect(s.sent[2].subject).toContain('محفوظة');
  });

  it('a paid tenant suspended by grace expiry gets winback but never trial_expired', async () => {
    const s = lifecycleSetup();
    s.store.cands = [trial({ status: 'suspended', suspendedAt: at('2027-02-01T10:00:00Z'), hasPaid: true, currentPeriodEnd: at('2027-01-10T10:00:00Z'), trialEndsAt: TRIAL_END })];
    await s.job.runOnce(at('2027-02-01T12:00:00Z'));
    expect(s.sent).toHaveLength(0);
    await s.job.runOnce(at('2027-02-08T12:00:00Z'));
    expect(s.sent).toHaveLength(1);
  });

  it('a failing email lands in failed[] and the rest continue', async () => {
    const s = lifecycleSetup({ emailFails: ['bad@example.com'] });
    const owners: Record<string, string> = { bad: 'bad@example.com', ok: 'ok@example.com' };
    s.billing.ownerEmail = (async (_t: unknown, id: string) => owners[id]) as never;
    s.store.cands = [trial({ tenantId: 'bad', subscriptionId: 'sb' }), trial({ tenantId: 'ok', subscriptionId: 'so' })];
    const r = await s.job.runOnce(at('2027-01-02T08:00:00Z'));
    expect(r.sent).toBe(1);
    expect(r.failed).toHaveLength(1);
    expect(r.failed[0]).toContain('bad');
    expect(s.sent.map((m) => m.to)).toEqual(['ok@example.com']);
    expect(s.alerts.map((a) => a.tenant).sort()).toEqual(['bad', 'ok']); // alert is committed even when the email fails
  });

  it('an unexpected error for one tenant does not stop the batch', async () => {
    const s = lifecycleSetup();
    const orig = s.billing.forTenant.bind(s.billing);
    s.billing.forTenant = (async (id: string, fn: never) => { if (id === 'bad') throw new Error('boom'); return orig(id, fn); }) as never;
    s.store.cands = [trial({ tenantId: 'bad', subscriptionId: 'sb' }), trial({ tenantId: 'ok', subscriptionId: 'so' })];
    const r = await s.job.runOnce(at('2027-01-02T08:00:00Z'));
    expect(r.sent).toBe(1);
    expect(r.failed).toEqual(['bad: boom']);
  });
});

// ---- Single source for dunning emails across BillingJob + LifecycleJob ----
class TenantRepo extends MemSubRepo {}

function bothJobs(state: Partial<SubState>) {
  const store = new MemBillingStore();
  store.dueTenants = [T];
  const card: MemCard = { tenantId: T, subscriptionId: 'sub1', token: encryptToken('card-token-123', KEY), last4: '4242', brand: 'visa', fingerprint: 'fp', isActive: true };
  store.cards.push(card);
  const gw = new FakeGateway();
  const repo = new TenantRepo({ status: 'active', planCode: 'pro', interval: 'month', trialEndsAt: null, currentPeriodEnd: at('2027-01-10T10:00:00Z'), paymentMethod: 'card', ...state });
  let nowRef = new Date();
  const subs = new SubscriptionService(repo, usage(10), new MemPlans(), () => nowRef);
  const audit = { record: async () => undefined } as unknown as AuditService;
  const webhook = new WebhookService(gw, store, subs, audit, new PaymentSucceededHooks(), KEY, () => nowRef);
  const notifications = {
    voice: async () => ({ honorific: 'mister', gender: 'male', displayName: 'أحمد', timezone: 'Africa/Cairo', quietStart: null, quietEnd: null }),
    enqueue: async () => ({ id: 'n', deliveries: 0 }),
  } as unknown as NotificationService;
  const sent: EmailMessage[] = [];
  const email = { delivers: true, send: async (m: EmailMessage) => { sent.push(m); } };
  const billingJob = new BillingJob(store, gw, repo, usage(10), subs, webhook, notifications, email, KEY, new MemPlans());
  const lstore = new MemLifecycleStore();
  const onboarding = { checklist: async () => [] } as unknown as OnboardingService;
  const lifecycle = new LifecycleJob(store, lstore, notifications, onboarding, email);
  // The store a real DB would give: the candidate mirrors the subscription row; suspendedAt is when billing suspended it.
  let suspAt: Date | null = null;
  const tick = async (iso: string) => {
    nowRef = at(iso);
    store.clock = () => nowRef;
    await billingJob.runOnce(nowRef);
    const s = repo.rec.state;
    if (s.status === 'suspended' && !suspAt) suspAt = nowRef;
    lstore.cands = [{ tenantId: T, status: s.status, subscriptionId: 'sub1', startedAt: TRIAL_START, planName: 'محترف', trialEndsAt: s.trialEndsAt, currentPeriodEnd: s.currentPeriodEnd, suspendedAt: s.status === 'suspended' ? suspAt : null, hasPaid: s.currentPeriodEnd !== null }];
    return lifecycle.runOnce(nowRef);
  };
  return { gw, sent, tick, repo };
}

describe('dunning emails have a single source', () => {
  it('a past_due tenant gets exactly one email per dunning day across both jobs', async () => {
    const s = bothJobs({});
    s.gw.nextChargeResult = { status: 'failed', providerTxnId: 'f', error: 'declined' };
    const counts: number[] = [];
    let seen = 0;
    for (const d of ['2027-01-07T08:00:00Z', '2027-01-10T11:00:00Z', '2027-01-13T09:00:00Z', '2027-01-15T09:00:00Z', '2027-01-16T09:00:00Z']) {
      s.gw.nextChargeResult = { status: 'failed', providerTxnId: `f-${d}`, error: 'declined' };
      const l = await s.tick(d);
      expect(l.sent).toBe(0); // the lifecycle pass adds nothing on any dunning day
      // a second tick the same day (hourly scheduler) adds nothing either
      await s.tick(d.replace(/T\d\d/, 'T20'));
      counts.push(s.sent.length - seen);
      seen = s.sent.length;
    }
    expect(counts).toEqual([1, 1, 1, 1, 1]); // reminder, failed d0, retry d3, last day d5, suspended d6
    expect(s.sent.map((m) => m.subject)).toEqual([
      expect.stringContaining('هيتجدد'), expect.stringContaining('حدّث وسيلة الدفع'), expect.stringContaining('حدّث وسيلة الدفع'), expect.stringContaining('آخر يوم'), expect.stringContaining('وقف مؤقتًا'),
    ]);
  });

  it('trial expiry: BillingJob sends no email, LifecycleJob sends the single trial_expired (also on a rerun)', async () => {
    const s = bothJobs({ status: 'trial', trialEndsAt: at('2027-01-31T10:00:00Z'), currentPeriodEnd: null, paymentMethod: null });
    const l = await s.tick('2027-02-01T08:00:00Z');
    expect(s.repo.rec.state.status).toBe('suspended');
    expect(l.sent).toBe(1);
    expect(s.sent).toHaveLength(1);
    expect(s.sent[0].text).toContain('أمان');
    expect(s.sent[0].subject).not.toContain('إيقاف');
    await s.tick('2027-02-01T20:00:00Z');
    await s.tick('2027-02-02T08:00:00Z');
    expect(s.sent).toHaveLength(1);
  });
});
