import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql, Transaction } from 'kysely';
import { z } from 'zod';
import { type AuditAction } from '../audit/audit.service';
import type { AccessClaims } from '../auth/tokens';
import { zUuid } from '../common/uuid';
import { parseBody } from '../common/validate';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { withTenant } from '../tenancy/with-tenant';

export const ACTIVITY_TOPICS = ['money', 'students', 'exams', 'settings'] as const;
export type ActivityTopic = (typeof ACTIVITY_TOPICS)[number];

/**
 * What the teacher reads about his own account: the changes a person decided and somebody may ask about later. The daily
 * work is left out (each payment is in the drawer, each mark and each approval on its exam, each absence on its class), and
 * so is what the server does by itself.
 */
export const ACTIVITY: Partial<Record<AuditAction, ActivityTopic>> = {
  'payment.reopened': 'money',
  'invoice.cancelled': 'money',
  'invoice.uncancelled': 'money',
  'invoice.adjusted': 'money',
  'invoice.extra_added': 'money',
  'invoice.extra_removed': 'money',
  'adjustment.confirmed': 'money',
  'adjustment.dismissed': 'money',
  'credit.applied': 'money',
  'credit.refunded': 'money',
  'money_conflict.resolved': 'money',
  'expense.saved': 'money',
  'expense.deleted': 'money',
  'billing_calendar.changed': 'money',
  'settings.billing_rules_changed': 'money',
  'student.terms_changed': 'money',
  'group.terms_changed': 'money',
  'student.deleted': 'students',
  'student.erased': 'students',
  'group.deleted': 'students',
  'pending_registration.converted': 'students',
  'pending_registration.dismissed': 'students',
  'access_code.rotated': 'students',
  'family_device.revoked': 'students',
  'consent.given': 'students',
  'consent.withdrawn': 'students',
  'exam.status_changed': 'exams',
  'exam.deleted': 'exams',
  'exam.regraded': 'exams',
  'exam_result.bonus_set': 'exams',
  'staff.created': 'settings',
  'staff.permissions_changed': 'settings',
  'staff.disabled': 'settings',
  'staff.enabled': 'settings',
  'staff.password_reset': 'settings',
  'settings.pay_to_changed': 'settings',
  'settings.slug_changed': 'settings',
  'settings.media_changed': 'settings',
  'teacher_link.deleted': 'settings',
  'exam_lan_secret.rotated': 'settings',
  'account.exported': 'settings',
  'account.erasure_requested': 'settings',
  'account.erasure_withdrawn': 'settings',
};

const listQuery = z
  .object({
    before: zUuid.optional(),
    limit: z.coerce.number().int().min(1).max(50).default(30),
    actor: zUuid.optional(),
    topic: z.enum(ACTIVITY_TOPICS).optional(),
  })
  .strict();

/** What a student or a group pays, as an audited change keeps it. */
type Terms = Record<string, unknown> | null;

export interface ActivityItem {
  id: string;
  at: string;
  action: string;
  topic: ActivityTopic;
  actor: { id: string; name: string } | null;
  /** Who or what it was done to; `id` only while there is something to open. */
  about: { kind: AboutKind; id: string | null; name: string } | null;
  /** The exam a mark belongs to. */
  exam: string | null;
  month: string | null;
  amount: string | null;
  /** The value before and after: a sum, a mark, a percentage, a role, a status or an address. */
  from: string | null;
  to: string | null;
  /** Words a person typed with it: the reason, the name of the booklet, the note of an expense. */
  note: string | null;
  /** An expense's category, a code's scope, a picture's kind, a conflict's outcome. */
  detail: string | null;
  terms: { before: Terms; after: Terms } | null;
}

const ABOUT = { student: 'student', group: 'group', exam: 'exam', staff_user: 'staff' } as const;
type AboutKind = (typeof ABOUT)[keyof typeof ABOUT];

type Data = Record<string, unknown>;
const text = (v: unknown): string | null => (typeof v === 'string' && v !== '' ? v : typeof v === 'number' ? String(v) : null);
const part = (d: Data, k: string): Data => (typeof d[k] === 'object' && d[k] !== null ? (d[k] as Data) : {});

/** The facts of one entry, each named; whatever else the audit kept stays on the server. */
function facts(action: string, d: Data): Pick<ActivityItem, 'month' | 'amount' | 'from' | 'to' | 'note' | 'detail' | 'terms'> {
  const before = part(d, 'before'), after = part(d, 'after');
  const out = { month: text(d.month), amount: null, from: null, to: null, note: null, detail: null, terms: null } as ReturnType<typeof facts>;
  switch (action) {
    case 'payment.reopened':
      return { ...out, amount: text(d.voided), note: text(d.reason) };
    case 'invoice.cancelled':
      return { ...out, amount: text(before.net), note: text(d.reason) };
    case 'invoice.uncancelled':
      return { ...out, amount: text(after.net) };
    case 'invoice.adjusted':
      return { ...out, from: text(before.net), to: text(after.net), note: text(d.reason) };
    case 'adjustment.confirmed':
      return { ...out, from: text(before.net), to: text(after.net) };
    case 'adjustment.dismissed':
      return { ...out, amount: text(d.delta) };
    case 'invoice.extra_added':
    case 'invoice.extra_removed':
      return { ...out, amount: text(d.amount), note: text(d.title) };
    case 'credit.applied':
    case 'credit.refunded':
      return { ...out, amount: text(d.amount), note: text(d.note) };
    case 'money_conflict.resolved':
      return { ...out, amount: text(d.amount), detail: text(d.resolution) };
    case 'expense.saved':
    case 'expense.deleted': {
      const x = action === 'expense.saved' ? after : before;
      const was = action === 'expense.saved' && before.amount !== after.amount ? text(before.amount) : null;
      return { ...out, month: text(x.date)?.slice(0, 7) ?? null, amount: text(x.amount), from: was, note: text(x.note), detail: text(x.category) };
    }
    case 'billing_calendar.changed':
      return { ...out, from: text(before.percent), to: text(after.percent) };
    case 'student.terms_changed':
    case 'group.terms_changed':
      return { ...out, terms: { before: d.before ? before : null, after } };
    case 'exam.status_changed':
      return { ...out, from: text(d.from), to: text(d.to) };
    case 'exam_result.bonus_set':
      return { ...out, from: text(d.manualBonusBefore), to: text(d.manualBonusAfter) };
    case 'staff.created':
      return { ...out, to: text(d.role) };
    case 'staff.permissions_changed':
      return { ...out, from: text(before.role), to: text(after.role) };
    case 'settings.pay_to_changed': {
      const at = (p: Data) => [text(p.wallet), text(p.instapay)].filter((v) => v !== null).join('، ') || null;
      return { ...out, from: at(before), to: at(after) };
    }
    case 'settings.slug_changed':
      return { ...out, from: text(d.before), to: text(d.after) };
    case 'settings.media_changed':
      return { ...out, detail: text(d.kind), to: text(d.after) === null ? null : 'set' };
    case 'access_code.rotated':
      return { ...out, detail: text(d.scope) };
    case 'teacher_link.deleted':
      return { ...out, detail: text(before.platform) };
    case 'pending_registration.dismissed':
      return { ...out, note: text(before.name) };
    default:
      return out;
  }
}

/** «مين عمل إيه»: the audit log as the teacher (and whoever manages his assistants) reads it. */
@Injectable()
export class ActivityService {
  constructor(@Inject(KYSELY) private readonly db: Kysely<DB>) {}

  list(user: AccessClaims, query: unknown): Promise<{ items: ActivityItem[]; next: string | null }> {
    const q = parseBody(listQuery, query);
    // Sums are for who may see payments, here as everywhere.
    const money = user.role === 'owner' || user.perms.includes(Permission.ViewPayments);
    const actions = (Object.entries(ACTIVITY) as [AuditAction, ActivityTopic][])
      .filter(([, t]) => (q.topic === undefined || t === q.topic) && (t !== 'money' || money))
      .map(([a]) => a);
    if (actions.length === 0) return Promise.resolve({ items: [], next: null });
    return withTenant(this.db, user.tid, async (trx) => {
      const rows = await trx
        .selectFrom('audit_log')
        .select(['id', 'at', 'action', 'data', 'actor_id', 'entity', 'entity_id'])
        .where('tenant_id', '=', user.tid)
        .where('actor_type', '=', 'staff')
        .where('action', 'in', actions)
        // A change of prices or of a class's roll cancels and brings back invoices by itself: those carry both keys.
        .where(sql<boolean>`not (action in ('invoice.cancelled', 'invoice.uncancelled') and data ? 'cancelReason' and data ? 'reason')`)
        // Getting an exam ready is part of making it; opening it and closing it are what somebody asks about.
        .where(sql<boolean>`not (action = 'exam.status_changed' and data->>'to' = 'ready')`)
        // The consent a registration brought came with the registration.
        .where(sql<boolean>`not (action = 'consent.given' and data->>'source' = 'registration')`)
        .$if(q.actor !== undefined, (b) => b.where('actor_id', '=', q.actor!))
        .$if(q.before !== undefined, (b) => b.where(sql<boolean>`(at, id) < (select c.at, c.id from audit_log c where c.id = ${q.before!})`))
        .orderBy('at', 'desc')
        .orderBy('id', 'desc')
        .limit(q.limit + 1)
        .execute();
      const page = rows.slice(0, q.limit).map((r) => ({ ...r, facts: (r.data ?? {}) as Data }));
      const named = await names(trx, page);
      return {
        items: page.map((r) => ({
          id: r.id,
          at: new Date(r.at).toISOString(),
          action: r.action,
          topic: ACTIVITY[r.action as AuditAction]!,
          actor: r.actor_id === null ? null : { id: r.actor_id, name: named.staff.get(r.actor_id)?.name ?? '' },
          about: aboutOf(r, named),
          exam: r.entity === 'exam_result' ? (named.exam.get(text(r.facts.examId) ?? '')?.name ?? null) : null,
          ...facts(r.action, r.facts),
        })),
        next: rows.length > q.limit ? page[page.length - 1].id : null,
      };
    });
  }
}

type Row = { action: string; actor_id: string | null; entity: string | null; entity_id: string | null; facts: Data };
type Names = Record<AboutKind, Map<string, { name: string; gone: boolean }>>;

/** What an entry points at: itself, or the student it is about. */
function subjectOf(r: Row): { kind: AboutKind; id: string } | null {
  if (r.entity !== null && r.entity in ABOUT) return r.entity_id === null ? null : { kind: ABOUT[r.entity as keyof typeof ABOUT], id: r.entity_id };
  const student = text(r.facts.studentId);
  return student === null ? null : { kind: 'student', id: student };
}

/** The names of a page's people, groups and exams: one read of each table, whatever the page holds. */
async function names(trx: Transaction<DB>, page: Row[]): Promise<Names> {
  const ids: Record<AboutKind, Set<string>> = { student: new Set(), group: new Set(), exam: new Set(), staff: new Set() };
  for (const r of page) {
    if (r.actor_id !== null) ids.staff.add(r.actor_id);
    const s = subjectOf(r);
    if (s) ids[s.kind].add(s.id);
    const exam = r.entity === 'exam_result' ? text(r.facts.examId) : null;
    if (exam) ids.exam.add(exam);
  }
  const read = async (kind: AboutKind, table: 'students' | 'groups' | 'exams' | 'staff_users', name: string, gone: string) => {
    if (ids[kind].size === 0) return new Map<string, { name: string; gone: boolean }>();
    const rows = await sql<{ id: string; name: string; gone: boolean }>`
      select id, ${sql.ref(name)} as name, ${sql.raw(gone)} as gone from ${sql.table(table)} where id = any(${[...ids[kind]]}::uuid[])`.execute(trx);
    return new Map(rows.rows.map((r) => [r.id, { name: r.name, gone: r.gone }]));
  };
  return {
    student: await read('student', 'students', 'name', 'deleted_at is not null'),
    group: await read('group', 'groups', 'name', "status = 'deleted'"),
    exam: await read('exam', 'exams', 'title', "status = 'deleted'"),
    staff: await read('staff', 'staff_users', 'display_name', 'false'),
  };
}

function aboutOf(r: Row, named: Names): ActivityItem['about'] {
  const s = subjectOf(r);
  if (!s) return null;
  const found = named[s.kind].get(s.id);
  return found ? { kind: s.kind, id: found.gone ? null : s.id, name: found.name } : null;
}
