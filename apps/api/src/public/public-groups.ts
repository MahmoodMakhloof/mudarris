import { sql, type Selectable, type Transaction } from 'kysely';
import { stripBidiControls } from '../common/text';
import type { DB, GroupsTable } from '../db/schema';

/** One stored group schedule item (group.commands `scheduleItem`). */
export interface PublicSlot {
  day: string;
  time: string;
  durationMinutes: number;
  location?: string;
}

/** A group as a visitor of the teacher's page sees it: no price, limit or count. */
export interface PublicGroup {
  /** What the registration form sends back when he asks for this group. */
  id: string;
  name: string;
  subject: string;
  gradeYear: string;
  isOnline: boolean;
  /** As many students as the teacher's limit. */
  full: boolean;
  slots: PublicSlot[];
}

const DAYS = new Set(['saturday', 'sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday']);
const TIME_RE = /^([01]\d|2[0-3]):[0-5]\d$/;

/**
 * Copies only the known slot keys, so nothing stored beside them can reach the public page. An item
 * without a valid day, HH:MM time and positive whole duration is dropped (null) rather than rendered as "undefined".
 */
function slot(raw: unknown): PublicSlot | null {
  if (!raw || typeof raw !== 'object') return null;
  const s = raw as Record<string, unknown>;
  if (typeof s.day !== 'string' || !DAYS.has(s.day) || typeof s.time !== 'string' || !TIME_RE.test(s.time)) return null;
  if (typeof s.durationMinutes !== 'number' || !Number.isInteger(s.durationMinutes) || s.durationMinutes <= 0) return null;
  return {
    day: s.day,
    time: s.time,
    durationMinutes: s.durationMinutes,
    ...(typeof s.location === 'string' ? { location: stripBidiControls(s.location) } : {}),
  };
}

type Row = Pick<Selectable<GroupsTable>, 'id' | 'name' | 'subject' | 'grade_year' | 'is_online' | 'schedule'> & { full: boolean };

const view = (g: Row): PublicGroup => ({
  id: g.id,
  name: stripBidiControls(g.name),
  subject: stripBidiControls(g.subject),
  gradeYear: g.grade_year,
  isOnline: g.is_online,
  full: g.full,
  slots: (Array.isArray(g.schedule) ? g.schedule : []).map(slot).filter((x): x is PublicSlot => x !== null),
});

/** The active groups of a tenant in display order. The caller asks first whether the teacher shows them. */
export async function publicGroups(trx: Transaction<DB>, tenantId: string): Promise<PublicGroup[]> {
  const rows = await trx
    .selectFrom('groups as g')
    .select([
      'g.id', 'g.name', 'g.subject', 'g.grade_year', 'g.is_online', 'g.schedule',
      sql<boolean>`g.max_students is not null and (
        select count(*) from students s
        where s.tenant_id = g.tenant_id and s.group_id = g.id and s.status = 'active' and s.deleted_at is null
      ) >= g.max_students`.as('full'),
    ])
    .where('g.tenant_id', '=', tenantId)
    .where('g.status', '=', 'active')
    .orderBy('g.sort_order')
    .orderBy('g.name')
    .execute();
  return rows.map(view);
}
