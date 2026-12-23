import type { Transaction } from 'kysely';
import type { DB } from '../db/schema';
import { apiError } from '../common/api-error';
import type { BillingStore, PaymentPatch, PaymentRow, PendingCard } from './billing.store';
import type { PlanCatalog } from './plan-catalog';
import { comparePlans, type BillingSettings, type Plan, type PlanCode } from './plans';
import type { SubState } from './subscription-machine';
import type { PlanChange, SaveOpts, SubRecord, SubscriptionRepo, SummaryRow, UsageCounter } from './subscription.service';

/** In-memory test doubles for the billing ports (no Postgres in unit tests). */
export const TRX = {} as Transaction<DB>;

/** What the migrations seed (0031 and 0041; pinned by test/billing/migration-0031.e2e-spec.ts). */
export const SEEDED_PLANS: readonly Plan[] = [
  { code: 'basic', nameAr: 'أساسي', tagline: 'للمدرس اللي لسه بيبدأ أو مجموعاته قليلة.', recommended: false, visible: true, priceMonthEgp: '199.00', priceYearEgp: '1990.00', maxStudents: 120, maxAssistants: 1 },
  { code: 'pro', nameAr: 'محترف', tagline: 'لأغلب المدرسين: مجموعات كتير وفريق مساعدين.', recommended: true, visible: true, priceMonthEgp: '399.00', priceYearEgp: '3990.00', maxStudents: 400, maxAssistants: 5 },
  { code: 'center', nameAr: 'خبير', tagline: 'للمدرس اللي طلابه كتير ومعاه فريق كامل.', recommended: false, visible: true, priceMonthEgp: '699.00', priceYearEgp: '6990.00', maxStudents: null, maxAssistants: 15 },
];

/** The seeded catalogue; `set` changes a plan the way an admin would. */
export class MemPlans implements PlanCatalog {
  plans = new Map<PlanCode, Plan>(SEEDED_PLANS.map((p) => [p.code, { ...p }]));
  conf: BillingSettings = { trialDays: 30, trialPlanCode: 'pro', pricesPublic: false };
  set(code: PlanCode, patch: Partial<Plan>) { this.plans.set(code, { ...this.plans.get(code)!, ...patch }); }
  async all() { return [...this.plans.values()].sort(comparePlans); }
  async get(_t: unknown, code: PlanCode) {
    const p = this.plans.get(code);
    if (!p) throw apiError(404, 'plan_not_found');
    return p;
  }
  async settings() { return this.conf; }
}

export interface MemEvent { id: string; tenantId: string | null; type: string; providerEventId?: string; payload: Record<string, unknown> }
export interface MemCard { tenantId: string; subscriptionId: string; token: string; last4: string; brand: string; fingerprint: string; isActive: boolean }

export class MemSubRepo implements SubscriptionRepo {
  rec: SubRecord;
  tenantStatus = '';
  summary: SummaryRow | null = null;
  events: { type: string; payload: Record<string, unknown> }[] = [];
  saves = 0;
  constructor(state: Partial<SubState> = {}) {
    this.rec = {
      id: 'sub1',
      priceEgp: state.status && state.status !== 'trial' ? '399.00' : '0.00',
      state: {
        status: 'trial', planCode: 'pro', interval: 'month', trialEndsAt: new Date('2027-01-04T22:00:00Z'), currentPeriodEnd: null,
        pastDueSince: null, autoRenew: true, cancelAtPeriodEnd: false, creditMonths: 0, paymentMethod: null, ...state,
      },
    };
  }
  /** Order of locking calls, to pin the lock order (tenant seq lock before the subscription row lock). */
  lockLog: string[] = [];
  async lockSeq() { this.lockLog.push('seq'); }
  async load(_t?: unknown, _tenant?: string, lock = true) { this.lockLog.push(lock ? 'sub_for_update' : 'sub_read'); return this.rec; }
  async save(_t: unknown, _tenant: string, state: SubState, opts: SaveOpts = {}) { this.rec = { id: 'sub1', state, priceEgp: opts.priceEgp ?? this.rec.priceEgp }; this.saves++; }
  async setTenantStatus(_t: unknown, _tenant: string, status: string) { this.tenantStatus = status; }
  async writeSummary(_t: unknown, _tenant: string, row: SummaryRow) { this.summary = row; }
  async addEvent(_t: unknown, _tenant: string, type: string, payload: Record<string, unknown>) { this.events.push({ type, payload }); }
  scheduled: PlanChange | null = null;
  async scheduledChange(): Promise<PlanChange | null> { return this.scheduled; }
}

export const usage = (students = 10, assistants = 0): UsageCounter => ({ count: async () => ({ students, assistants }) });

export class MemBillingStore implements BillingStore {
  payments = new Map<string, PaymentRow>();
  events: MemEvent[] = [];
  cards: MemCard[] = [];
  email: string | null = 'owner@example.com';
  subId: string | null = 'sub1';
  private seq = 0;

  async platform<T>(fn: (t: Transaction<DB>) => Promise<T>) { return fn(TRX); }
  async anon<T>(fn: (t: Transaction<DB>) => Promise<T>) { return fn(TRX); }
  /** Tenant request paths (no platform bypass); same lock model as forTenant. */
  tenantCalls = 0;
  async tenant<T>(tenantId: string, fn: (t: Transaction<DB>) => Promise<T>) { this.tenantCalls++; return this.forTenant(tenantId, fn); }
  /** Models pg_advisory_xact_lock: the lock is held until the transaction (forTenant callback) finishes. */
  private lockTail = new Map<string, Promise<void>>();
  private releases = new Map<object, () => void>();
  async forTenant<T>(_tenantId: string, fn: (t: Transaction<DB>) => Promise<T>) {
    const trx = {} as Transaction<DB>;
    try {
      return await fn(trx);
    } finally {
      this.releases.get(trx)?.();
    }
  }
  lockCalls = 0;
  async lockCheckout(trx: Transaction<DB>, tenantId: string) {
    this.lockCalls++;
    const prev = this.lockTail.get(tenantId) ?? Promise.resolve();
    let release!: () => void;
    this.lockTail.set(tenantId, new Promise<void>((r) => (release = r)));
    this.releases.set(trx, release);
    await prev;
  }
  async findPayment(_t: unknown, id: string) { return this.payments.get(id) ?? null; }
  async findPaymentByOrder(_t: unknown, orderId: string) { return [...this.payments.values()].find((p) => p.providerOrderId === orderId) ?? null; }
  async findRecentPending(_t: unknown, q: { tenantId: string; planCode: string; interval: string; kind: string; since: Date }) {
    await Promise.resolve();
    return [...this.payments.values()].find((p) => p.tenantId === q.tenantId && p.planCode === q.planCode && p.interval === q.interval && p.kind === q.kind && p.status === 'pending' && p.createdAt >= q.since) ?? null;
  }
  clock = () => new Date();
  async insertPayment(_t: unknown, p: Omit<PaymentRow, 'createdAt' | 'status' | 'providerOrderId' | 'providerTxnId'>) {
    await Promise.resolve();
    this.payments.set(p.id, { ...p, status: 'pending', providerOrderId: null, providerTxnId: null, createdAt: this.clock() });
  }
  async updatePayment(_t: unknown, id: string, patch: PaymentPatch) {
    const p = this.payments.get(id)!;
    const { raw } = patch;
    if (raw) this.rawWrites.push(raw);
    const next = { ...p } as PaymentRow;
    if (patch.status !== undefined) next.status = patch.status;
    if (patch.providerOrderId !== undefined) next.providerOrderId = patch.providerOrderId;
    if (patch.providerTxnId !== undefined) next.providerTxnId = patch.providerTxnId;
    if (raw && typeof (raw as { checkout_url?: string }).checkout_url === 'string') next.checkoutUrl = (raw as { checkout_url: string }).checkout_url;
    this.payments.set(id, next);
    this.patches.push({ id, patch });
  }
  patches: { id: string; patch: PaymentPatch }[] = [];
  rawWrites: object[] = [];
  lastError(id: string) { return [...this.patches].reverse().find((x) => x.id === id && x.patch.error !== undefined)?.patch.error; }
  async subscriptionId() { return this.subId; }
  async listDueTenants() { return this.dueTenants; }
  dueTenants: string[] = [];
  async activeCard(_t: unknown, tenantId: string) {
    const c = [...this.cards].reverse().find((x) => x.tenantId === tenantId && x.isActive);
    return c ? { token: c.token, last4: c.last4 } : null;
  }
  async hasSuccessfulPayment(_t: unknown, tenantId: string) { return [...this.payments.values()].some((p) => p.tenantId === tenantId && p.status === 'success'); }
  async listPending(_t: unknown, q: { after: Date; before: Date; limit: number; notCheckedSince: Date }) {
    const checked = (id: string) => this.events.some((e) => e.type === 'reconcile_checked' && e.payload.paymentId === id && new Date(e.payload.at as string) > q.notCheckedSince);
    return [...this.payments.values()].filter((p) => p.status === 'pending' && p.createdAt > q.after && p.createdAt < q.before && !checked(p.id)).slice(0, q.limit);
  }
  async oldestInFlightCharge(_t: unknown, tenantId: string) {
    const rows = [...this.payments.values()].filter((p) => p.tenantId === tenantId && p.kind === 'renewal' && p.status === 'pending' && !!p.providerOrderId?.startsWith('charge:'));
    return rows.length ? new Date(Math.min(...rows.map((p) => p.createdAt.getTime()))) : null;
  }
  async ownerEmail() { return this.email; }
  async insertEvent(_t: unknown, e: { tenantId: string | null; type: string; providerEventId?: string; payload: object }) {
    if (e.providerEventId && this.events.some((x) => x.providerEventId === e.providerEventId)) return null;
    const id = `ev${++this.seq}`;
    this.events.push({ id, tenantId: e.tenantId, type: e.type, providerEventId: e.providerEventId, payload: e.payload as Record<string, unknown> });
    return id;
  }
  async eventPayload(_t: unknown, providerEventId: string) { return this.events.find((e) => e.providerEventId === providerEventId)?.payload ?? null; }
  async findPendingCard(_t: unknown, q: { providerOrderId: string | null; paymentId: string }): Promise<PendingCard | null> {
    const attached = new Set(this.events.filter((e) => e.type === 'card_token_attached').map((e) => e.payload.pendingId));
    const hit = [...this.events].reverse().find((e) => e.type === 'card_token_pending' && !attached.has(e.id) && ((q.providerOrderId && e.payload.orderId === q.providerOrderId) || e.payload.paymentId === q.paymentId));
    if (!hit) return null;
    const p = hit.payload as { token: string; last4: string; brand: string; fingerprint: string };
    return { eventId: hit.id, token: p.token, last4: p.last4, brand: p.brand, fingerprint: p.fingerprint };
  }
  async saveCard(_t: unknown, c: { tenantId: string; subscriptionId: string; token: string; last4: string; brand: string; fingerprint: string }) {
    if (this.cards.some((x) => x.tenantId === c.tenantId && x.isActive && x.last4 === c.last4 && x.fingerprint === c.fingerprint)) return false;
    for (const x of this.cards) if (x.tenantId === c.tenantId) x.isActive = false;
    this.cards.push({ ...c, isActive: true });
    return true;
  }
}
