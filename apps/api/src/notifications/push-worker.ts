import { Inject, Injectable, Logger } from '@nestjs/common';
import { Kysely, sql } from 'kysely';
import { newId } from '../common/ids';
import { KYSELY } from '../db/kysely';
import type { DB, DeliveryStatus } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';
import { CHANNEL, type NotificationKind } from './kinds';
import { scrubToken } from './push/fcm-sender';
import { PUSH_SENDER, type PushSender } from './push/push-sender';

export const PUSH_BATCH = 50;
export const PUSH_LEASE_SECONDS = 120;
export const PUSH_CONCURRENCY = 10;
export const PUSH_MAX_ATTEMPTS = 8;
const EXPIRE_AFTER_MS = 24 * 3_600_000;
const BACKOFF_BASE_MS = 30_000;
const BACKOFF_CAP_MS = 3_600_000;
const LAST_ERROR_MAX = 500;
/** C16 breaker: once a run has this many sender outcomes ... */
export const PUSH_BREAKER_MIN_OUTCOMES = 10;
/** ... and more than this share of them are dead, it stops pruning for the rest of the run. */
export const PUSH_BREAKER_DEAD_RATIO = 0.5;

export interface PushRunResult {
  claimed: number;
  sent: number;
  retried: number;
  dead: number;
  failed: number;
  expired: number;
  skipped: number;
}

/** One row of claim_notification_deliveries (0028). attempts already counts this claim. */
interface Claimed {
  delivery_id: string;
  tenant_id: string;
  notification_id: string;
  kind: string;
  title: string;
  body: string;
  student_id: string | null;
  audience: string | null;
  push_token: string | null;
  attempts: number;
  notification_created_at: Date;
}

type Outcome = Exclude<keyof PushRunResult, 'claimed'>;

/** Per-run state: tokens pruned so far, and the C16 dead-ratio breaker. */
interface RunState {
  deadTokens: Set<string>;
  outcomes: number;
  deads: number;
  tripped: boolean;
}

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, Math.trunc(v)));

/**
 * The push delivery worker. Claims due deliveries across all tenants (SECURITY DEFINER claim, SKIP
 * LOCKED + a lease), sends with bounded concurrency and acks each row in its tenant context, fenced
 * by this run's claim id: a stale worker whose lease ran out (and whose row another run re-claimed)
 * updates nothing. At-least-once: a crash between send and ack resends after the lease, under the
 * same collapse key (= notificationId).
 *
 * Dead tokens are pruned everywhere (prune_push_token) and remembered for the rest of this run;
 * later runs resolve the pruned token as NULL at claim and skip (ruling C1). A row already in
 * flight in another pool slot may still send once (C11: harmless, FCM answers dead again).
 * C16 breaker: once a run has >= 10 sender outcomes and more than half are dead, it stops pruning
 * and leaves later dead-classified rows pending (retry with backoff); one error line, no tokens.
 */
@Injectable()
export class PushWorker {
  private readonly logger = new Logger(PushWorker.name);

  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Inject(PUSH_SENDER) private readonly sender: PushSender,
  ) {}

  /** Claims up to `limit` due deliveries, sends with concurrency 10, acks with the claim id as a fence. */
  async runOnce(now: Date, opts: { limit?: number; leaseSeconds?: number } = {}): Promise<PushRunResult> {
    const limit = clamp(opts.limit ?? PUSH_BATCH, 1, 200);
    const lease = clamp(opts.leaseSeconds ?? PUSH_LEASE_SECONDS, 1, 3600);
    const claim = newId();
    const { rows } = await sql<Claimed>`
      select * from claim_notification_deliveries(${now}, ${limit}, ${lease}, ${claim}::uuid)
    `.execute(this.db);

    const result: PushRunResult = { claimed: rows.length, sent: 0, retried: 0, dead: 0, failed: 0, expired: 0, skipped: 0 };
    const state: RunState = { deadTokens: new Set<string>(), outcomes: 0, deads: 0, tripped: false };
    let next = 0;
    const lane = async () => {
      while (next < rows.length) {
        const row = rows[next++];
        try {
          const outcome = await this.process(row, now, claim, state);
          if (outcome) result[outcome]++;
        } catch (err) {
          // A bug (or a crash mid-delivery): leave the row claimed; the lease expiry retries it.
          // M7: the error may echo the push token; never log it.
          const scrub = (v: string | undefined) => (v === undefined ? undefined : scrubToken(v, row.push_token ?? ''));
          this.logger.error(
            `push delivery ${row.delivery_id} (tenant ${row.tenant_id}) failed unexpectedly: ${scrub((err as Error)?.message ?? String(err))}`,
            scrub((err as Error)?.stack),
          );
        }
      }
    };
    await Promise.all(Array.from({ length: Math.min(PUSH_CONCURRENCY, rows.length) }, lane));
    return result;
  }

  /** Returns the outcome counted for this row, or null when the fenced ack matched nothing (stale claim). */
  private async process(row: Claimed, now: Date, claim: string, state: RunState): Promise<Outcome | null> {
    const { deadTokens } = state;
    const finish = (status: DeliveryStatus, set: Fields, outcome: Outcome) =>
      this.finish(row, claim, status, set).then((ok) => (ok ? outcome : null));

    if (now.getTime() - new Date(row.notification_created_at).getTime() > EXPIRE_AFTER_MS) {
      return finish('expired', {}, 'expired');
    }
    const token = row.push_token;
    if (token === null || deadTokens.has(token)) return finish('skipped', {}, 'skipped');

    const kind = row.kind as NotificationKind;
    const data: Record<string, string> = { notificationId: row.notification_id, kind: row.kind, tenantId: row.tenant_id };
    if (row.student_id) data.studentId = row.student_id;
    if (row.audience) data.audience = row.audience;
    const r = await this.sender.send({
      token,
      title: row.title,
      body: row.body,
      data,
      channelId: CHANNEL[kind] ?? 'school',
      collapseKey: row.notification_id,
    });
    if (r.ok) {
      this.breakerTrips(state, false);
      return finish('sent', { sent_at: now, last_error: null }, 'sent');
    }

    const lastError = scrubToken(r.error, token).slice(0, LAST_ERROR_MAX);
    const retry = (retryAfterMs?: number) => {
      if (row.attempts >= PUSH_MAX_ATTEMPTS) return finish('failed', { last_error: lastError }, 'failed');
      const backoff = Math.min(BACKOFF_BASE_MS * 2 ** (row.attempts - 1), BACKOFF_CAP_MS);
      const delay = Math.max(backoff, retryAfterMs ?? 0);
      return finish('pending', { next_attempt_at: new Date(now.getTime() + delay), claimed_until: null, last_error: lastError }, 'retried');
    };
    switch (r.kind) {
      case 'dead': {
        if (this.breakerTrips(state, true)) return retry();
        deadTokens.add(token);
        const outcome = await finish('dead', { last_error: lastError }, 'dead');
        await sql`select prune_push_token(${token})`.execute(this.db);
        return outcome;
      }
      case 'fatal':
        this.breakerTrips(state, false);
        return finish('failed', { last_error: lastError }, 'failed');
      case 'retry': {
        this.breakerTrips(state, false);
        return retry(r.retryAfterMs);
      }
    }
  }

  /**
   * C16 breaker: counts one sender outcome and returns whether this run has stopped pruning. It
   * trips once at least 10 outcomes are in and more than half are dead: a misconfigured deploy
   * (wrong project, revoked sender) must never wipe every token. A tripped run leaves the remaining
   * dead-classified rows pending for a later retry, and logs one error line (no tokens).
   */
  private breakerTrips(state: RunState, dead: boolean): boolean {
    state.outcomes++;
    if (dead) state.deads++;
    if (
      !state.tripped &&
      state.outcomes >= PUSH_BREAKER_MIN_OUTCOMES &&
      state.deads > state.outcomes * PUSH_BREAKER_DEAD_RATIO
    ) {
      state.tripped = true;
      this.logger.error(
        `push breaker tripped: ${state.deads} of ${state.outcomes} outcomes in this run were dead; no more tokens are pruned this run (check the FCM project / service account)`,
      );
    }
    return state.tripped;
  }

  /** The fenced ack: only this claim's still-pending row. Returns whether a row was updated. */
  private async finish(row: Claimed, claim: string, status: DeliveryStatus, set: Fields): Promise<boolean> {
    const r = await withTenant(this.db, row.tenant_id, (trx) =>
      trx
        .updateTable('notification_deliveries')
        .set({ status, ...set })
        .where('id', '=', row.delivery_id)
        .where('claim_id', '=', claim)
        .where('status', '=', 'pending')
        .executeTakeFirst(),
    );
    return Number(r.numUpdatedRows) === 1;
  }
}

type Fields = { sent_at?: Date; last_error?: string | null; next_attempt_at?: Date; claimed_until?: null };
