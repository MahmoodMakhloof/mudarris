import { Inject, Injectable } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { AuditService } from '../audit/audit.service';
import { apiError } from '../common/api-error';
import { CLOCK, type Clock } from '../common/clock';
import { newId } from '../common/ids';
import type { DB, GuardianConsentsTable } from '../db/schema';

export type ConsentSource = GuardianConsentsTable['source'];
export type ConsentDecision = GuardianConsentsTable['decision'];

/** What the admin panel decided (/admin/consent): whether guardians are asked, and what they read. */
export interface ConsentRules {
  asked: boolean;
  version: number;
  text: string;
  /** Consent to this text or a later one still counts. */
  acceptedFrom: number;
}

/** Where one student stands. `none` also when the consent was to a text that no longer counts. */
export interface ConsentState {
  status: 'none' | ConsentDecision;
  at: string | null;
  source: ConsentSource | null;
  guardianName: string | null;
}

const NOBODY: ConsentState = { status: 'none', at: null, source: null, guardianName: null };

/**
 * The guardian's consent to a student's data being kept (Egypt's data law; migration 0043). It comes from the form on the
 * teacher's page, the link a parent opens, the family app, or a signed paper the teacher marks. Nothing is asked and
 * nothing is shown to anybody while the switch in the admin panel is off. Records are only ever added.
 */
@Injectable()
export class ConsentService {
  constructor(
    private readonly audit: AuditService,
    @Inject(CLOCK) private readonly clock: Clock,
  ) {}

  async rules(trx: Transaction<DB>): Promise<ConsentRules> {
    const r = await trx
      .selectFrom('consent_settings as s')
      .innerJoin('consent_texts as t', 't.version', 's.version')
      .select(['s.asked', 's.version', 's.accepted_from', 't.body'])
      .executeTakeFirstOrThrow();
    return { asked: r.asked, version: r.version, text: r.body, acceptedFrom: r.accepted_from };
  }

  async stateOf(trx: Transaction<DB>, studentId: string, rules: ConsentRules): Promise<ConsentState> {
    const r = await trx
      .selectFrom('guardian_consents')
      .select(['decision', 'source', 'text_version', 'guardian_name', 'decided_at'])
      .where('student_id', '=', studentId)
      .orderBy('decided_at', 'desc')
      .orderBy('id', 'desc')
      .limit(1)
      .executeTakeFirst();
    if (!r || (r.decision === 'given' && r.text_version < rules.acceptedFrom)) return NOBODY;
    return { status: r.decision, at: new Date(r.decided_at as unknown as Date).toISOString(), source: r.source, guardianName: r.guardian_name };
  }

  /** What a guardian is shown: null while nobody is asked. */
  async forGuardian(trx: Transaction<DB>, studentId: string) {
    const rules = await this.rules(trx);
    if (!rules.asked) return null;
    return { version: rules.version, text: rules.text, ...(await this.stateOf(trx, studentId, rules)) };
  }

  /**
   * A guardian says yes with his own hand. He agrees to what he read: when the text changed meanwhile the answer is
   * 409 `consent_changed`, and he reads the new one. A second yes changes nothing.
   */
  async giveByGuardian(
    trx: Transaction<DB>,
    p: { tenantId: string; studentId: string; source: Exclude<ConsentSource, 'paper'>; version: number; guardianName: string; at?: Date; actorId?: string | null },
  ): Promise<ConsentState> {
    const rules = await this.rules(trx);
    if (!rules.asked || p.version !== rules.version) throw apiError(409, 'consent_changed', 'The consent text has changed');
    const now = await this.stateOf(trx, p.studentId, rules);
    if (now.status === 'given') return now;
    await this.add(trx, { ...p, decision: 'given', recordedBy: null });
    return this.stateOf(trx, p.studentId, rules);
  }

  /** A registration that becomes a student brings the consent given on the form, dated then. */
  async fromRegistration(
    trx: Transaction<DB>,
    p: { tenantId: string; studentId: string; version: number; guardianName: string; at: Date; actorId: string },
  ): Promise<void> {
    await this.add(trx, { ...p, source: 'registration', decision: 'given', recordedBy: null });
  }

  /** The teacher holds a signed paper, or was asked to take a consent back. */
  async recordPaper(
    trx: Transaction<DB>,
    p: { tenantId: string; studentId: string; decision: ConsentDecision; guardianName: string | null; staffId: string },
  ): Promise<ConsentState> {
    const rules = await this.rules(trx);
    const now = await this.stateOf(trx, p.studentId, rules);
    if (now.status === p.decision || (p.decision === 'withdrawn' && now.status === 'none')) return now;
    await this.add(trx, { ...p, source: 'paper', version: rules.version, recordedBy: p.staffId, actorId: p.staffId });
    return this.stateOf(trx, p.studentId, rules);
  }

  /** The active students without a consent that counts. Inside the caller's tenant. */
  async missing(trx: Transaction<DB>): Promise<{ asked: boolean; total: number; missing: string[] }> {
    const rules = await this.rules(trx);
    const { rows } = await sql<{ id: string; has: boolean }>`
      select s.id, coalesce(c.decision = 'given' and c.text_version >= ${rules.acceptedFrom}, false) as has
      from students s
      left join lateral (
        select g.decision, g.text_version from guardian_consents g
        where g.tenant_id = s.tenant_id and g.student_id = s.id
        order by g.decided_at desc, g.id desc limit 1
      ) c on true
      where s.deleted_at is null and s.status = 'active'
      order by s.id`.execute(trx);
    return { asked: rules.asked, total: rows.length, missing: rows.filter((r) => !r.has).map((r) => r.id) };
  }

  private async add(
    trx: Transaction<DB>,
    p: {
      tenantId: string;
      studentId: string;
      decision: ConsentDecision;
      source: ConsentSource;
      version: number;
      guardianName: string | null;
      recordedBy: string | null;
      at?: Date;
      actorId?: string | null;
    },
  ): Promise<void> {
    await trx
      .insertInto('guardian_consents')
      .values({
        id: newId(),
        tenant_id: p.tenantId,
        student_id: p.studentId,
        decision: p.decision,
        source: p.source,
        text_version: p.version,
        guardian_name: p.guardianName,
        recorded_by: p.recordedBy,
        decided_at: p.at ?? new Date(this.clock()),
      })
      .execute();
    await this.audit.record(trx, {
      tenantId: p.tenantId,
      actorType: p.source === 'paper' || p.source === 'registration' ? 'staff' : 'family',
      actorId: p.actorId ?? null,
      action: p.decision === 'given' ? 'consent.given' : 'consent.withdrawn',
      entity: 'student',
      entityId: p.studentId,
      data: { source: p.source, textVersion: p.version },
    });
  }
}
