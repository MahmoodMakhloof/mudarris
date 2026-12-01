export interface FamilyScheduleItem {
  day: string;
  time: string;
  durationMinutes: number;
  location?: string;
}

export interface FamilyStudentView {
  id: string;
  name: string;
  status: 'active' | 'inactive' | 'suspended';
  joinDate: string | null;
  group: {
    id: string;
    name: string;
    subject: string;
    stage: string;
    gradeYear: string;
    isOnline: boolean;
    schedule: FamilyScheduleItem[];
  } | null;
  privateSchedule: FamilyScheduleItem[] | null;
}

interface StudentRow {
  id: string;
  name: string;
  status: 'active' | 'inactive' | 'suspended';
  join_date: string | null;
  is_private: boolean;
  private_schedule: unknown;
}
interface GroupRow {
  id: string;
  name: string;
  subject: string;
  stage: string;
  grade_year: string;
  is_online: boolean;
  schedule: unknown;
  status: 'active' | 'archived' | 'deleted';
}

const DAYS = ['saturday', 'sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday'];
const TIME = /^([01]\d|2[0-3]):[0-5]\d$/;

/** Whitelists schedule item keys (a schedule jsonb is never passed through as-is); malformed items are skipped. */
export function scheduleItems(raw: unknown): FamilyScheduleItem[] {
  if (!Array.isArray(raw)) return [];
  const out: FamilyScheduleItem[] = [];
  for (const i of raw as Record<string, unknown>[]) {
    if (!i || typeof i !== 'object') continue;
    if (typeof i.day !== 'string' || !DAYS.includes(i.day)) continue;
    if (typeof i.time !== 'string' || !TIME.test(i.time)) continue;
    if (typeof i.durationMinutes !== 'number' || !Number.isInteger(i.durationMinutes) || i.durationMinutes < 15 || i.durationMinutes > 480) continue;
    out.push({ day: i.day, time: i.time, durationMinutes: i.durationMinutes, ...(typeof i.location === 'string' && i.location ? { location: i.location } : {}) });
  }
  return out;
}

/** Same for both scopes. Omits phones, parent, discount/fee fields, family id, card code, notes, group colour/price/capacity. */
export function familyStudentView(s: StudentRow, g: GroupRow | null): FamilyStudentView {
  return {
    id: s.id,
    name: s.name,
    status: s.status,
    joinDate: s.join_date,
    group:
      g && g.status !== 'deleted'
        ? { id: g.id, name: g.name, subject: g.subject, stage: g.stage, gradeYear: g.grade_year, isOnline: g.is_online, schedule: scheduleItems(g.schedule) }
        : null,
    privateSchedule: s.is_private ? scheduleItems(s.private_schedule) : null,
  };
}
