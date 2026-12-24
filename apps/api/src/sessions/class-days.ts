import { sql, type Transaction } from 'kysely';
import type { DB } from '../db/schema';

/** A class's log and its change of plan, as every reader gets it. */
export interface ClassDay {
  /** The day the timetable has it (or the day of an extra class). */
  date: string;
  topic: string | null;
  homework: string | null;
  plan: 'cancelled' | 'moved' | 'extra' | null;
  /** Of a moved class: the day it is held instead. */
  newDate: string | null;
  /** `HH:MM`, of a moved or an extra class. */
  newTime: string | null;
  durationMinutes: number | null;
  /** Told to the families with the change. */
  note: string | null;
}

export type ClassDayRow = ClassDay & { id: string; groupId: string; updatedBy: string };

const columns = (trx: Transaction<DB>) =>
  trx
    .selectFrom('class_days')
    .select([
      'id',
      'group_id as groupId',
      'topic',
      'homework',
      'plan',
      'new_time as newTime',
      'duration_minutes as durationMinutes',
      'plan_note as note',
      'updated_by as updatedBy',
      sql<string>`to_char(date, 'YYYY-MM-DD')`.as('date'),
      sql<string | null>`to_char(new_date, 'YYYY-MM-DD')`.as('newDate'),
    ]);

const view = (r: ClassDayRow): ClassDayRow => ({
  id: r.id,
  groupId: r.groupId,
  date: r.date,
  topic: r.topic,
  homework: r.homework,
  plan: r.plan,
  newDate: r.newDate,
  newTime: r.newTime,
  durationMinutes: r.durationMinutes,
  note: r.note,
  updatedBy: r.updatedBy,
});

/** The feed's rows by id. */
export async function loadClassDays(trx: Transaction<DB>, ids: string[]): Promise<Map<string, ClassDayRow>> {
  const rows = await columns(trx).where('id', 'in', ids).execute();
  return new Map(rows.map((r) => [r.id, view(r as ClassDayRow)]));
}

export async function classDay(trx: Transaction<DB>, groupId: string, date: string): Promise<ClassDayRow | null> {
  const r = await columns(trx).where('group_id', '=', groupId).where('date', '=', date).executeTakeFirst();
  return r ? view(r as ClassDayRow) : null;
}

/** What a class was about, under the day it was held. */
export interface ClassLog {
  groupId: string;
  /** The new day of a moved class. */
  held: string;
  topic: string | null;
  homework: string | null;
}

/** The logs of some groups from `from` to `to`, by the day the class was held. */
export async function classLogsOf(trx: Transaction<DB>, tenantId: string, groupIds: string[], from: string, to: string): Promise<ClassLog[]> {
  if (groupIds.length === 0) return [];
  const held = sql<string>`coalesce(case when plan = 'moved' then new_date end, date)`;
  return trx
    .selectFrom('class_days')
    .select(['group_id as groupId', 'topic', 'homework', sql<string>`to_char(${held}, 'YYYY-MM-DD')`.as('held')])
    .where('tenant_id', '=', tenantId)
    .where('group_id', 'in', groupIds)
    .where((eb) => eb.or([eb('topic', 'is not', null), eb('homework', 'is not', null)]))
    .where(sql<boolean>`${held} between ${from}::date and ${to}::date`)
    .orderBy(held)
    .execute();
}

/** The rows of a group from `from` to `to`, by day; a class that was moved into these days counts as in them. */
export async function classDaysOf(trx: Transaction<DB>, tenantId: string, groupId: string, from: string, to: string): Promise<ClassDayRow[]> {
  const rows = await columns(trx)
    .where('tenant_id', '=', tenantId)
    .where('group_id', '=', groupId)
    .where((eb) => eb.or([eb.and([eb('date', '>=', from), eb('date', '<=', to)]), eb.and([eb('new_date', '>=', from), eb('new_date', '<=', to)])]))
    .orderBy('date')
    .execute();
  return rows.map((r) => view(r as ClassDayRow));
}
